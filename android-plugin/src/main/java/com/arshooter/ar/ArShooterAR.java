package com.arshooter.ar;

import android.app.Activity;
import android.content.ContentValues;
import android.content.Context;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Looper;
import android.provider.MediaStore;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraManager;
import android.media.Image;
import android.opengl.GLES11Ext;
import android.opengl.GLES20;
import android.view.Surface;

import androidx.annotation.NonNull;

import com.google.ar.core.ArCoreApk;
import com.google.ar.core.Camera;
import com.google.ar.core.CameraIntrinsics;
import com.google.ar.core.CameraConfig;
import com.google.ar.core.CameraConfigFilter;
import com.google.ar.core.Config;
import com.google.ar.core.Coordinates2d;
import com.google.ar.core.Frame;
import com.google.ar.core.Plane;
import com.google.ar.core.Pose;
import com.google.ar.core.Session;
import com.google.ar.core.TrackingState;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

import androidx.credentials.ClearCredentialStateRequest;
import androidx.credentials.Credential;
import androidx.credentials.CredentialManager;
import androidx.credentials.CredentialManagerCallback;
import androidx.credentials.CustomCredential;
import androidx.credentials.GetCredentialRequest;
import androidx.credentials.GetCredentialResponse;
import androidx.credentials.exceptions.ClearCredentialException;
import androidx.credentials.exceptions.GetCredentialCancellationException;
import androidx.credentials.exceptions.GetCredentialException;
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption;
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential;
import com.google.mlkit.vision.barcode.common.Barcode;
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions;
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning;

import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.EnumSet;
import java.util.HashSet;
import java.util.Set;
import java.util.List;

import javax.microedition.khronos.opengles.GL10;

/**
 * ARCore for the game. ARCore follows where the phone is in the room (it sees you walk),
 * finds the floor, and says how far the real thing in the middle of the screen is.
 *
 * Godot runs the game on the same thread as onGLDrawFrame, so the getters below read
 * what the last frame left, without locks.
 */
public class ArShooterAR extends GodotPlugin {
	private Session session;
	private boolean wanted;          // the game asked to start
	private boolean resumed;
	private boolean installAsked;
	private String status = "";

	private int textureId = -1;
	// The game's own camera texture (an ExternalTexture): ARCore draws the picture
	// straight into it on the GPU, so nothing is copied and the picture is not late.
	private int gameTexture = -1;
	private int boundTexture = -1;
	private final float[] screenUV = new float[8];   // texture spot of the screen corners: bottom-left, bottom-right, top-left, top-right
	private float projFov = 0f;                       // what the screen shows, top to bottom, in degrees
	private long lastStamp;
	private int viewWidth = 1, viewHeight = 1;
	private boolean geometryDirty = true;
	private int sensorOrientation = 90;

	// what the last frame left
	private final float[] pose = new float[8];   // x y z, quaternion x y z w, tracking (0 stopped, 1 paused, 2 tracking)
	private final float[] intrinsics = new float[4];  // fx fy of the picture, picture width and height
	private byte[] imageY = new byte[0];
	private byte[] imageUV = new byte[0];
	private int imageWidth, imageHeight;
	private long frameId;
	private float floorY = Float.NaN;
	private float centerDepth = -1f;
	private boolean depthOn;

	// what the camera sees under the cross (people, vest markers): asked for, then read later
	private Vision vision;
	private boolean visionWanted, visionPeople, visionTags;
	private int visionId;

	// GPS, for rooms outdoors
	private LocationManager locations;
	private LocationListener listener;
	private volatile double lat, lon;
	private volatile float accuracy;
	private volatile long fixAt;           // when the last good fix came (ms), 0 = none yet
	private volatile boolean fixFromGps;

	public ArShooterAR(Godot godot) {
		super(godot);
	}

	private Vision vision() {
		if (vision == null) vision = new Vision(getActivity().getApplicationContext());
		return vision;
	}

	@NonNull
	@Override
	public String getPluginName() {
		return "ArShooterAR";
	}

	@NonNull
	@Override
	public Set<SignalInfo> getPluginSignals() {
		Set<SignalInfo> s = new HashSet<>();
		s.add(new SignalInfo("qr_scanned", String.class));
		s.add(new SignalInfo("qr_failed", String.class));
		s.add(new SignalInfo("google_signed_in", String.class, String.class));
		s.add(new SignalInfo("google_failed", String.class));
		return s;
	}

	/**
	 * Opens Google's QR scanner (it comes with Play Services: no camera permission, nothing
	 * running until the player taps the button). Answers with qr_scanned(text) or qr_failed(why).
	 */
	@UsedByGodot
	public void scanQr() {
		Activity a = getActivity();
		if (a == null) {
			emitSignal("qr_failed", "no screen");
			return;
		}
		a.runOnUiThread(() -> {
			GmsBarcodeScannerOptions options = new GmsBarcodeScannerOptions.Builder()
					.setBarcodeFormats(Barcode.FORMAT_QR_CODE)
					.build();
			GmsBarcodeScanning.getClient(a, options).startScan()
					.addOnSuccessListener(code -> {
						String text = code.getRawValue() == null ? "" : code.getRawValue();
						runOnRenderThread(() -> emitSignal("qr_scanned", text));
					})
					.addOnCanceledListener(() -> runOnRenderThread(() -> emitSignal("qr_failed", "cancel")))
					.addOnFailureListener(e -> {
						String why = String.valueOf(e.getMessage());
						runOnRenderThread(() -> emitSignal("qr_failed", why));
					});
		});
	}

	/**
	 * "Sign in with Google" (Credential Manager). webClientId is the Web client ID the
	 * server checks the token against. Answers google_signed_in(idToken, name) or google_failed(why).
	 */
	@UsedByGodot
	public void googleSignIn(String webClientId) {
		Activity a = getActivity();
		if (a == null) {
			emitSignal("google_failed", "no screen");
			return;
		}
		a.runOnUiThread(() -> {
			GetSignInWithGoogleOption option = new GetSignInWithGoogleOption.Builder(webClientId).build();
			GetCredentialRequest request = new GetCredentialRequest.Builder().addCredentialOption(option).build();
			CredentialManager.create(a).getCredentialAsync(a, request, null, Runnable::run,
					new CredentialManagerCallback<GetCredentialResponse, GetCredentialException>() {
						@Override
						public void onResult(GetCredentialResponse r) {
							Credential c = r.getCredential();
							if (c instanceof CustomCredential
									&& GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL.equals(c.getType())) {
								try {
									GoogleIdTokenCredential g = GoogleIdTokenCredential.createFrom(c.getData());
									String name = g.getDisplayName() == null ? "" : g.getDisplayName();
									String token = g.getIdToken();
									runOnRenderThread(() -> emitSignal("google_signed_in", token, name));
								} catch (Exception e) {
									runOnRenderThread(() -> emitSignal("google_failed", "bad answer"));
								}
							} else {
								runOnRenderThread(() -> emitSignal("google_failed", "not google"));
							}
						}

						@Override
						public void onError(@NonNull GetCredentialException e) {
							String why = e instanceof GetCredentialCancellationException ? "cancel" : e.getClass().getSimpleName() + ": " + e.getMessage();
							runOnRenderThread(() -> emitSignal("google_failed", why));
						}
					});
		});
	}

	/** Forget the account on this phone, so next time Google asks which account to use. */
	@UsedByGodot
	public void googleSignOut() {
		Activity a = getActivity();
		if (a == null) return;
		CredentialManager.create(a).clearCredentialStateAsync(new ClearCredentialStateRequest(), null, Runnable::run,
				new CredentialManagerCallback<Void, ClearCredentialException>() {
					@Override
					public void onResult(Void v) {}

					@Override
					public void onError(@NonNull ClearCredentialException e) {}
				});
	}

	/** 2 = this phone can use ARCore, 1 = still checking, 0 = it cannot. */
	@UsedByGodot
	public int availability() {
		Activity a = getActivity();
		if (a == null) return 0;
		ArCoreApk.Availability av = ArCoreApk.getInstance().checkAvailability(a);
		if (av.isTransient()) return 1;
		return av.isSupported() ? 2 : 0;
	}

	@UsedByGodot
	public String getStatus() {
		return status;
	}

	/** Starts ARCore. The camera permission must already be given. */
	@UsedByGodot
	public void start() {
		wanted = true;
		Activity a = getActivity();
		if (a != null) a.runOnUiThread(this::openSession);
	}

	@UsedByGodot
	public void stop() {
		wanted = false;
		Activity a = getActivity();
		if (a != null) a.runOnUiThread(() -> {
			if (session != null) {
				resumed = false;
				session.pause();
				session.close();
				session = null;
			}
			frameId = 0;
			floorY = Float.NaN;
			status = "";
		});
	}

	private void openSession() {
		Activity a = getActivity();
		if (a == null || !wanted) return;
		try {
			if (session == null) {
				ArCoreApk.InstallStatus s = ArCoreApk.getInstance().requestInstall(a, !installAsked);
				if (s == ArCoreApk.InstallStatus.INSTALL_REQUESTED) {
					installAsked = true;
					status = "install";
					return; // comes back in onMainResume
				}
				Session ns = new Session(a);
				// a camera at 60 pictures a second, if this phone has one: smoother when you turn
				// and the sharpest picture it offers to read (up to 1920 wide): vest markers are read on it
				try {
					CameraConfigFilter filter = new CameraConfigFilter(ns)
							.setTargetFps(EnumSet.of(CameraConfig.TargetFps.TARGET_FPS_60));
					List<CameraConfig> list = ns.getSupportedCameraConfigs(filter);
					if (list.isEmpty()) list = ns.getSupportedCameraConfigs(new CameraConfigFilter(ns));
					CameraConfig best = null;
					for (CameraConfig cc : list) {
						int w = cc.getImageSize().getWidth();
						if (w > 1920) continue;
						if (best == null || w > best.getImageSize().getWidth()) best = cc;
					}
					if (best != null) ns.setCameraConfig(best);
				} catch (Throwable ignored) {
				}
				Config c = new Config(ns);
				c.setUpdateMode(Config.UpdateMode.LATEST_CAMERA_IMAGE);
				c.setFocusMode(Config.FocusMode.AUTO);
				c.setPlaneFindingMode(Config.PlaneFindingMode.HORIZONTAL);
				c.setLightEstimationMode(Config.LightEstimationMode.DISABLED);
				depthOn = ns.isDepthModeSupported(Config.DepthMode.AUTOMATIC);
				c.setDepthMode(depthOn ? Config.DepthMode.AUTOMATIC : Config.DepthMode.DISABLED);
				ns.configure(c);
				readSensorOrientation(a, ns.getCameraConfig().getCameraId());
				session = ns;
				geometryDirty = true;
			}
			session.resume();
			resumed = true;
			status = "ok";
		} catch (Throwable t) {
			status = "error: " + t.getClass().getSimpleName();
			resumed = false;
		}
	}

	private void readSensorOrientation(Activity a, String cameraId) {
		try {
			CameraManager m = (CameraManager) a.getSystemService(Context.CAMERA_SERVICE);
			Integer o = m.getCameraCharacteristics(cameraId).get(CameraCharacteristics.SENSOR_ORIENTATION);
			if (o != null) sensorOrientation = o;
		} catch (Throwable ignored) {
		}
	}

	@Override
	public void onMainResume() {
		if (wanted) openSession();
	}

	@Override
	public void onMainPause() {
		if (session != null && resumed) {
			resumed = false;
			session.pause();
		}
	}

	@Override
	public void onGLSurfaceChanged(GL10 gl, int width, int height) {
		viewWidth = width;
		viewHeight = height;
		geometryDirty = true;
	}

	private int displayRotation() {
		Activity a = getActivity();
		if (a == null) return Surface.ROTATION_90;
		return a.getWindowManager().getDefaultDisplay().getRotation();
	}

	@Override
	public void onGLDrawFrame(GL10 gl) {
		Session s = session;
		if (s == null || !resumed) return;
		try {
			if (textureId < 0) {
				int[] t = new int[1];
				GLES20.glGenTextures(1, t, 0);
				textureId = t[0];
				GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId);
				GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR);
				GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR);
				GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, 0);
			}
			int tex = gameTexture >= 0 ? gameTexture : textureId;
			if (tex != boundTexture) {
				s.setCameraTextureName(tex);
				boundTexture = tex;
				geometryDirty = true;
			}
			if (geometryDirty) {
				s.setDisplayGeometry(displayRotation(), viewWidth, viewHeight);
				geometryDirty = false;
			}
			Frame f = s.update();
			Camera c = f.getCamera();
			TrackingState ts = c.getTrackingState();
			Pose p = c.getDisplayOrientedPose();
			pose[0] = p.tx();
			pose[1] = p.ty();
			pose[2] = p.tz();
			pose[3] = p.qx();
			pose[4] = p.qy();
			pose[5] = p.qz();
			pose[6] = p.qw();
			pose[7] = ts == TrackingState.TRACKING ? 2 : (ts == TrackingState.PAUSED ? 1 : 0);

			CameraIntrinsics ci = c.getImageIntrinsics();
			float[] focal = ci.getFocalLength();
			int[] dims = ci.getImageDimensions();
			intrinsics[0] = focal[0];
			intrinsics[1] = focal[1];
			intrinsics[2] = dims[0];
			intrinsics[3] = dims[1];

			if (gameTexture >= 0) {
				// the picture is already in the game's texture: only say where the screen corners fall on it
				if (f.hasDisplayGeometryChanged() || screenUV[0] == 0f && screenUV[2] == 0f && screenUV[4] == 0f) {
					f.transformCoordinates2d(Coordinates2d.OPENGL_NORMALIZED_DEVICE_COORDINATES,
							new float[] {-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f},
							Coordinates2d.TEXTURE_NORMALIZED, screenUV);
				}
				float[] proj = new float[16];
				c.getProjectionMatrix(proj, 0, 0.05f, 100f);
				if (proj[5] > 0f) projFov = (float) Math.toDegrees(2.0 * Math.atan(1.0 / proj[5]));
				long stamp = f.getTimestamp();
				if (stamp != lastStamp) {
					lastStamp = stamp;
					frameId++;
				}
			} else {
				copyImage(f);
			}
			findFloor(s);
			readDepth(f);
			if (visionWanted) takeVisionPicture(f);
		} catch (Throwable t) {
			status = "error: " + t.getClass().getSimpleName();
		}
	}

	private void copyImage(Frame f) {
		Image img;
		try {
			img = f.acquireCameraImage();
		} catch (Throwable notYet) {
			return;
		}
		try {
			int w = img.getWidth(), h = img.getHeight();
			int cw = w / 2, chh = h / 2;
			if (imageY.length != w * h) imageY = new byte[w * h];
			if (imageUV.length != cw * chh * 2) imageUV = new byte[cw * chh * 2];
			Image.Plane[] planes = img.getPlanes();

			ByteBuffer yb = planes[0].getBuffer();
			int yStride = planes[0].getRowStride();
			for (int row = 0; row < h; row++) {
				yb.position(row * yStride);
				yb.get(imageY, row * w, w);
			}

			ByteBuffer ub = planes[1].getBuffer();
			ByteBuffer vb = planes[2].getBuffer();
			int uStride = planes[1].getRowStride(), uPix = planes[1].getPixelStride();
			int vStride = planes[2].getRowStride(), vPix = planes[2].getPixelStride();
			int i = 0;
			for (int row = 0; row < chh; row++) {
				int ur = row * uStride, vr = row * vStride;
				for (int col = 0; col < cw; col++) {
					imageUV[i++] = ub.get(ur + col * uPix);
					imageUV[i++] = vb.get(vr + col * vPix);
				}
			}
			imageWidth = w;
			imageHeight = h;
			frameId++;
		} finally {
			img.close();
		}
	}

	private void findFloor(Session s) {
		float lowest = Float.NaN;
		for (Plane p : s.getAllTrackables(Plane.class)) {
			if (p.getTrackingState() != TrackingState.TRACKING || p.getSubsumedBy() != null) continue;
			if (p.getType() != Plane.Type.HORIZONTAL_UPWARD_FACING) continue;
			float y = p.getCenterPose().ty();
			if (Float.isNaN(lowest) || y < lowest) lowest = y;
		}
		if (!Float.isNaN(lowest)) floorY = lowest;
	}

	private void readDepth(Frame f) {
		if (!depthOn) return;
		Image d;
		try {
			d = f.acquireDepthImage16Bits();
		} catch (Throwable notYet) {
			return;
		}
		try {
			Image.Plane pl = d.getPlanes()[0];
			ByteBuffer b = pl.getBuffer().order(ByteOrder.nativeOrder());
			int x = d.getWidth() / 2, y = d.getHeight() / 2;
			int mm = b.getShort(y * pl.getRowStride() + x * pl.getPixelStride()) & 0xFFFF;
			centerDepth = mm > 0 ? mm / 1000f : -1f;
		} finally {
			d.close();
		}
	}

	// ---------------- people and vest markers ----------------

	/**
	 * With ARCore: look at the next camera picture for people (the model) and/or vest
	 * markers. Answers an id (read the answer with getVision), or -1 if still busy.
	 */
	@UsedByGodot
	public int requestVision(boolean people, boolean tags) {
		if (session == null || vision().isBusy() || visionWanted) return -1;
		visionWanted = true;
		visionPeople = people;
		visionTags = tags;
		visionId = vision().newId();
		return visionId;
	}

	private void takeVisionPicture(Frame f) {
		Image img;
		try {
			img = f.acquireCameraImage();
		} catch (Throwable notYet) {
			return;   // try on the next frame
		}
		visionWanted = false;
		try {
			int turns = getImageInfoTurns();
			Vision.Job j = Vision.make(new Vision.ImagePixels(img), img.getWidth(), img.getHeight(), turns, visionPeople, visionTags);
			j.id = visionId;
			float[] v = new float[6];
			f.transformCoordinates2d(Coordinates2d.IMAGE_NORMALIZED, new float[] {0f, 0f, 1f, 0f, 0f, 1f},
					Coordinates2d.VIEW_NORMALIZED, v);
			j.toView = new float[] {v[0], v[1], v[2] - v[0], v[3] - v[1], v[4] - v[0], v[5] - v[1]};
			vision().submit(j);
		} catch (Throwable t) {
			vision().error = t.getClass().getSimpleName();
			vision().submit(new Vision.Job());
		} finally {
			img.close();
		}
	}

	/**
	 * Without ARCore: the game gives Godot's camera picture (brightness w*h, color at half
	 * size) and how many quarter turns make it upright. Answers an id, or -1 if still busy.
	 */
	@UsedByGodot
	public int visionImage(byte[] y, byte[] uv, int w, int h, int turns, boolean people, boolean tags) {
		if (vision().isBusy() || y == null || y.length < w * h) return -1;
		int id = vision().newId();
		vision().submitArrays(id, y, uv == null ? new byte[0] : uv, w, h, turns, people, tags);
		return id;
	}

	/**
	 * The last answer: id, space (1 = screen 0..1, 0 = upright picture 0..1), number of people,
	 * number of markers, milliseconds; then x0 y0 x1 y1 score per person; then id x y size 0 per marker.
	 */
	@UsedByGodot
	public float[] getVision() {
		return vision().getResult();
	}

	@UsedByGodot
	public boolean visionBusy() {
		return vision != null && (vision.isBusy() || visionWanted);
	}

	@UsedByGodot
	public String visionError() {
		return vision == null ? "" : vision.error;
	}

	private int getImageInfoTurns() {
		int deg;
		switch (displayRotation()) {
			case Surface.ROTATION_90: deg = 90; break;
			case Surface.ROTATION_180: deg = 180; break;
			case Surface.ROTATION_270: deg = 270; break;
			default: deg = 0;
		}
		return ((sensorOrientation - deg + 360) % 360) / 90;
	}

	// ---------------- GPS ----------------

	/** Starts GPS (the permission must already be given). Fixes come about once a second. */
	@UsedByGodot
	public void startGps() {
		Activity a = getActivity();
		if (a == null) return;
		a.runOnUiThread(() -> {
			if (listener != null) return;
			locations = (LocationManager) a.getSystemService(Context.LOCATION_SERVICE);
			listener = new LocationListener() {
				@Override
				public void onLocationChanged(@NonNull Location l) {
					boolean gps = LocationManager.GPS_PROVIDER.equals(l.getProvider());
					long t = System.currentTimeMillis();
					// a network fix (rough) only when GPS has said nothing for a while
					if (!gps && fixFromGps && t - fixAt < 5000) return;
					lat = l.getLatitude();
					lon = l.getLongitude();
					accuracy = l.hasAccuracy() ? l.getAccuracy() : 30f;
					fixFromGps = gps;
					fixAt = t;
				}

				@Override
				public void onStatusChanged(String p, int status, Bundle extras) {}

				@Override
				public void onProviderEnabled(@NonNull String p) {}

				@Override
				public void onProviderDisabled(@NonNull String p) {}
			};
			try {
				locations.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000, 0f, listener, Looper.getMainLooper());
			} catch (Throwable ignored) {
			}
			try {
				locations.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 2000, 0f, listener, Looper.getMainLooper());
			} catch (Throwable ignored) {
			}
		});
	}

	@UsedByGodot
	public void stopGps() {
		Activity a = getActivity();
		if (a == null) return;
		a.runOnUiThread(() -> {
			if (locations != null && listener != null) locations.removeUpdates(listener);
			listener = null;
		});
	}

	/** "lat,lon,accuracy in m,age in s", or "" before the first fix. */
	@UsedByGodot
	public String getGps() {
		if (fixAt == 0) return "";
		return lat + "," + lon + "," + accuracy + "," + (System.currentTimeMillis() - fixAt) / 1000f;
	}

	/** Is GPS on in the phone's settings? */
	@UsedByGodot
	public boolean gpsEnabled() {
		Activity a = getActivity();
		if (a == null) return false;
		LocationManager m = (LocationManager) a.getSystemService(Context.LOCATION_SERVICE);
		try {
			return m.isProviderEnabled(LocationManager.GPS_PROVIDER);
		} catch (Throwable t) {
			return false;
		}
	}

	// ---------------- saving the marker to print ----------------

	/** Saves a PNG in the phone's pictures (Pictures/AR Shooter). "" if done, else why not. */
	@UsedByGodot
	public String savePicture(byte[] png, String name) {
		Activity a = getActivity();
		if (a == null) return "no screen";
		if (Build.VERSION.SDK_INT < 29) return "old android";
		try {
			ContentValues v = new ContentValues();
			v.put(MediaStore.Images.Media.DISPLAY_NAME, name);
			v.put(MediaStore.Images.Media.MIME_TYPE, "image/png");
			v.put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/AR Shooter");
			Uri u = a.getContentResolver().insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, v);
			if (u == null) return "no place";
			try (OutputStream os = a.getContentResolver().openOutputStream(u)) {
				if (os == null) return "no place";
				os.write(png);
			}
			return "";
		} catch (Throwable t) {
			return t.getClass().getSimpleName();
		}
	}

	/** The game gives its ExternalTexture's id: from now on ARCore draws the camera into it. */
	@UsedByGodot
	public void useTexture(int id) {
		gameTexture = id;
	}

	/** Where the screen's corners are on the camera texture (0..1): bottom-left, bottom-right, top-left, top-right. */
	@UsedByGodot
	public float[] getScreenUV() {
		return screenUV;
	}

	/** What the screen shows of the camera, top to bottom, in degrees (0 until known). */
	@UsedByGodot
	public float getProjectionFov() {
		return projFov;
	}

	/** Where the phone is: x y z, then its turn as a quaternion x y z w, then tracking (2 = good). */
	@UsedByGodot
	public float[] getPose() {
		return pose;
	}

	/** Grows by one with each new camera picture. */
	@UsedByGodot
	public int getFrameId() {
		return (int) frameId;
	}

	/** Brightness of the picture, one byte per pixel. */
	@UsedByGodot
	public byte[] getImageY() {
		return imageY;
	}

	/** Color of the picture at half size: two bytes per pixel. */
	@UsedByGodot
	public byte[] getImageUV() {
		return imageUV;
	}

	/** Picture width, height, and how many quarter turns (clockwise) make it upright on screen. */
	@UsedByGodot
	public int[] getImageInfo() {
		int deg;
		switch (displayRotation()) {
			case Surface.ROTATION_90: deg = 90; break;
			case Surface.ROTATION_180: deg = 180; break;
			case Surface.ROTATION_270: deg = 270; break;
			default: deg = 0;
		}
		int turns = ((sensorOrientation - deg + 360) % 360) / 90;
		return new int[] {imageWidth, imageHeight, turns};
	}

	/** Focal length x and y of the camera picture in pixels, then its width and height. */
	@UsedByGodot
	public float[] getIntrinsics() {
		return intrinsics;
	}

	/** Height of the floor in ARCore's world, or NaN while not found yet. */
	@UsedByGodot
	public float getFloorY() {
		return floorY;
	}

	/** How far the real thing in the middle of the screen is, in meters; -1 if not known. */
	@UsedByGodot
	public float getCenterDepth() {
		return centerDepth;
	}

	@UsedByGodot
	public boolean hasDepth() {
		return depthOn;
	}
}
