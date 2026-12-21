package com.arshooter.ar;

import android.content.Context;
import android.media.Image;

import org.tensorflow.lite.Interpreter;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * What the camera sees under the cross, worked out on one picture at a time (only when the
 * player shoots or aims, never on every frame):
 *  - people: a small model (EfficientDet-Lite0, Apache 2.0) on a 320x320 square from the middle;
 *  - markers: AprilTag 36h11 on the player's vest, read in C on the middle of the picture.
 * The work runs on its own thread; the game asks with request..() and reads the answer later.
 *
 * Places are given "upright" (the picture turned the way the screen shows it, 0..1), or,
 * with ARCore, straight on the screen (0..1) because ARCore says how its picture lies on it.
 */
final class Vision {
	static {
		System.loadLibrary("arshooter_tags");
	}

	static native float[] detectTags(byte[] gray, int w, int h, float decimate);

	static final int SIZE = 320;               // the model's picture
	static final float MIN_SCORE = 0.45f;      // below this, not a person

	/** Reads one pixel of a camera picture: brightness and the two color values. */
	interface Pixels {
		int y(int x, int yy);
		int u(int x, int yy);
		int v(int x, int yy);
		void rowY(int yy, int x0, byte[] dst, int off, int n);
	}

	/** An ARCore camera picture (YUV_420_888), read before it is closed. */
	static final class ImagePixels implements Pixels {
		final ByteBuffer yb, ub, vb;
		final int yRow, yPix, uRow, uPix, vRow, vPix;

		ImagePixels(Image img) {
			Image.Plane[] p = img.getPlanes();
			yb = p[0].getBuffer(); yRow = p[0].getRowStride(); yPix = p[0].getPixelStride();
			ub = p[1].getBuffer(); uRow = p[1].getRowStride(); uPix = p[1].getPixelStride();
			vb = p[2].getBuffer(); vRow = p[2].getRowStride(); vPix = p[2].getPixelStride();
		}

		public int y(int x, int yy) { return yb.get(yy * yRow + x * yPix) & 0xFF; }
		public int u(int x, int yy) { return ub.get((yy >> 1) * uRow + (x >> 1) * uPix) & 0xFF; }
		public int v(int x, int yy) { return vb.get((yy >> 1) * vRow + (x >> 1) * vPix) & 0xFF; }

		public void rowY(int yy, int x0, byte[] dst, int off, int n) {
			if (yPix == 1) {
				ByteBuffer d = yb.duplicate();
				d.position(yy * yRow + x0);
				d.get(dst, off, n);
			} else {
				for (int i = 0; i < n; i++) dst[off + i] = yb.get(yy * yRow + (x0 + i) * yPix);
			}
		}
	}

	/** A picture Godot's own camera gave: brightness w*h, then color at half size (two bytes a pixel). */
	static final class ArrayPixels implements Pixels {
		final byte[] y, uv;
		final int w;

		ArrayPixels(byte[] y, byte[] uv, int w) { this.y = y; this.uv = uv; this.w = w; }

		public int y(int x, int yy) { return y[yy * w + x] & 0xFF; }
		public int u(int x, int yy) {
			int i = ((yy >> 1) * (w >> 1) + (x >> 1)) * 2;
			return i < uv.length ? uv[i] & 0xFF : 128;
		}
		public int v(int x, int yy) {
			int i = ((yy >> 1) * (w >> 1) + (x >> 1)) * 2 + 1;
			return i < uv.length ? uv[i] & 0xFF : 128;
		}
		public void rowY(int yy, int x0, byte[] dst, int off, int n) { System.arraycopy(y, yy * w + x0, dst, off, n); }
	}

	/** One picture to look at. */
	static final class Job {
		int id;
		long started;
		int w, h, turns;               // the raw picture, and quarter turns to make it upright
		byte[] rgb;                    // the model's square, or null (people not asked)
		float sqX, sqY, sqW, sqH;      // where that square is in the upright picture (0..1)
		byte[] gray;                   // the middle of the raw picture, for markers, or null
		int gx, gy, gw, gh;            // where that part is in the raw picture (pixels)
		float[] toView;                // raw 0..1 -> screen 0..1 (ox, oy, ax, ay, bx, by), or null
	}

	private final Context context;
	private final ExecutorService worker = Executors.newSingleThreadExecutor();
	private Interpreter model;
	private boolean modelFailed;
	private ByteBuffer input;
	private volatile boolean busy;
	private volatile float[] result = new float[] {0, 0, 0, 0, 0};
	private int nextId;
	String error = "";

	Vision(Context context) {
		this.context = context;
	}

	boolean isBusy() {
		return busy;
	}

	float[] getResult() {
		return result;
	}

	int newId() {
		busy = true;
		return ++nextId;
	}

	// ---------------- turning the picture upright ----------------

	/** Upright place (0..1) -> raw place (0..1). The same rule as the game's camera shader. */
	static void toRaw(float px, float py, int turns, float[] out) {
		switch (turns & 3) {
			case 1: out[0] = py; out[1] = 1f - px; break;
			case 2: out[0] = 1f - px; out[1] = 1f - py; break;
			case 3: out[0] = 1f - py; out[1] = px; break;
			default: out[0] = px; out[1] = py;
		}
	}

	/** Raw place (0..1) -> upright place (0..1). */
	static void toUpright(float qx, float qy, int turns, float[] out) {
		switch (turns & 3) {
			case 1: out[0] = 1f - qy; out[1] = qx; break;
			case 2: out[0] = 1f - qx; out[1] = 1f - qy; break;
			case 3: out[0] = qy; out[1] = 1f - qx; break;
			default: out[0] = qx; out[1] = qy;
		}
	}

	/** Takes what is needed from the picture (quick: a 320x320 square and the middle in grey). */
	static Job make(Pixels px, int w, int h, int turns, boolean people, boolean tags) {
		Job j = new Job();
		j.started = System.nanoTime();
		j.w = w;
		j.h = h;
		j.turns = turns & 3;
		boolean odd = (j.turns & 1) == 1;
		int uw = odd ? h : w, uh = odd ? w : h;
		if (people) {
			int s = Math.min(uw, uh);
			j.sqX = (uw - s) / 2f / uw;
			j.sqY = (uh - s) / 2f / uh;
			j.sqW = (float) s / uw;
			j.sqH = (float) s / uh;
			j.rgb = new byte[SIZE * SIZE * 3];
			float[] q = new float[2];
			int k = 0;
			for (int row = 0; row < SIZE; row++) {
				float uy = j.sqY + (row + 0.5f) / SIZE * j.sqH;
				for (int col = 0; col < SIZE; col++) {
					float ux = j.sqX + (col + 0.5f) / SIZE * j.sqW;
					toRaw(ux, uy, j.turns, q);
					int x = Math.min(w - 1, Math.max(0, (int) (q[0] * w)));
					int yy = Math.min(h - 1, Math.max(0, (int) (q[1] * h)));
					int Y = px.y(x, yy);
					int U = px.u(x, yy) - 128;
					int V = px.v(x, yy) - 128;
					j.rgb[k++] = clamp(Y + 1.402f * V);
					j.rgb[k++] = clamp(Y - 0.344f * U - 0.714f * V);
					j.rgb[k++] = clamp(Y + 1.772f * U);
				}
			}
		}
		if (tags) {
			// the middle of the picture, sharp: markers are small, and they are near the cross
			j.gw = Math.max(16, (int) (w * (w >= h ? 0.6f : 0.8f)));
			j.gh = Math.max(16, (int) (h * (w >= h ? 0.8f : 0.6f)));
			j.gx = (w - j.gw) / 2;
			j.gy = (h - j.gh) / 2;
			j.gray = new byte[j.gw * j.gh];
			for (int row = 0; row < j.gh; row++) px.rowY(j.gy + row, j.gx, j.gray, row * j.gw, j.gw);
		}
		return j;
	}

	private static byte clamp(float v) {
		int i = (int) v;
		return (byte) (i < 0 ? 0 : (i > 255 ? 255 : i));
	}

	// ---------------- the work, on its own thread ----------------

	void submit(Job j) {
		worker.execute(() -> {
			try {
				result = run(j);
			} catch (Throwable t) {
				error = t.getClass().getSimpleName() + ": " + t.getMessage();
				result = new float[] {j.id, 0, 0, 0, -1};
			}
			busy = false;
		});
	}

	/** For Godot's own camera: the picture is copied here, the work is done on the thread. */
	void submitArrays(int id, byte[] y, byte[] uv, int w, int h, int turns, boolean people, boolean tags) {
		worker.execute(() -> {
			try {
				Job j = make(new ArrayPixels(y, uv, w), w, h, turns, people, tags);
				j.id = id;
				result = run(j);
			} catch (Throwable t) {
				error = t.getClass().getSimpleName() + ": " + t.getMessage();
				result = new float[] {id, 0, 0, 0, -1};
			}
			busy = false;
		});
	}

	private float[] run(Job j) {
		float[] people = j.rgb != null ? findPeople(j) : new float[0];
		float[] tags = j.gray != null ? findTags(j) : new float[0];
		float ms = (System.nanoTime() - j.started) / 1e6f;
		float[] out = new float[5 + people.length + tags.length];
		out[0] = j.id;
		out[1] = j.toView != null ? 1 : 0;
		out[2] = people.length / 5;
		out[3] = tags.length / 5;
		out[4] = ms;
		System.arraycopy(people, 0, out, 5, people.length);
		System.arraycopy(tags, 0, out, 5 + people.length, tags.length);
		return out;
	}

	private boolean loadModel() {
		if (model != null) return true;
		if (modelFailed) return false;
		try (InputStream in = context.getAssets().open("person_detector.tflite")) {
			ByteArrayOutputStream bytes = new ByteArrayOutputStream();
			byte[] b = new byte[65536];
			int n;
			while ((n = in.read(b)) > 0) bytes.write(b, 0, n);
			byte[] all = bytes.toByteArray();
			ByteBuffer buf = ByteBuffer.allocateDirect(all.length).order(ByteOrder.nativeOrder());
			buf.put(all);
			buf.rewind();
			Interpreter.Options o = new Interpreter.Options();
			o.setNumThreads(2);   // leave the other cores to the game
			model = new Interpreter(buf, o);
			input = ByteBuffer.allocateDirect(SIZE * SIZE * 3).order(ByteOrder.nativeOrder());
			return true;
		} catch (Throwable t) {
			modelFailed = true;
			error = "model: " + t.getClass().getSimpleName() + ": " + t.getMessage();
			return false;
		}
	}

	/** People: x0 y0 x1 y1 score each. */
	private float[] findPeople(Job j) {
		if (!loadModel()) return new float[0];
		input.rewind();
		input.put(j.rgb);
		input.rewind();
		// the usual order of this model: boxes, classes, scores, count
		float[][][] boxes = new float[1][25][4];
		float[][] classes = new float[1][25];
		float[][] scores = new float[1][25];
		float[] count = new float[1];
		Map<Integer, Object> outs = new HashMap<>();
		outs.put(0, boxes);
		outs.put(1, classes);
		outs.put(2, scores);
		outs.put(3, count);
		model.runForMultipleInputsOutputs(new Object[] {input}, outs);
		int n = Math.min(25, (int) count[0]);
		float[] tmp = new float[n * 5];
		int k = 0;
		float[] a = new float[2], b = new float[2];
		for (int i = 0; i < n; i++) {
			if ((int) classes[0][i] != 0 || scores[0][i] < MIN_SCORE) continue;   // 0 = person
			float ymin = boxes[0][i][0], xmin = boxes[0][i][1], ymax = boxes[0][i][2], xmax = boxes[0][i][3];
			place(j, j.sqX + xmin * j.sqW, j.sqY + ymin * j.sqH, a);
			place(j, j.sqX + xmax * j.sqW, j.sqY + ymax * j.sqH, b);
			tmp[k++] = Math.min(a[0], b[0]);
			tmp[k++] = Math.min(a[1], b[1]);
			tmp[k++] = Math.max(a[0], b[0]);
			tmp[k++] = Math.max(a[1], b[1]);
			tmp[k++] = scores[0][i];
		}
		float[] out = new float[k];
		System.arraycopy(tmp, 0, out, 0, k);
		return out;
	}

	/** Markers: id, center x, y, size (side, as a part of the picture's height), 0. */
	private float[] findTags(Job j) {
		float[] d = detectTags(j.gray, j.gw, j.gh, j.gw > 1100 ? 1.5f : 1f);
		int n = (int) d[0];
		float[] tmp = new float[n * 5];
		int k = 0;
		float[] up = new float[2], c = new float[2];
		boolean odd = (j.turns & 1) == 1;
		float uh = odd ? j.w : j.h;
		for (int i = 0; i < n; i++) {
			int o = 1 + i * 13;
			int hamming = (int) d[o + 1];
			float margin = d[o + 2];
			if (hamming > 1 || margin < (hamming == 0 ? 25f : 60f)) continue;   // not sure enough
			float side = 0f;
			for (int s = 0; s < 4; s++) {
				int t = (s + 1) % 4;
				side += (float) Math.hypot(d[o + 5 + t * 2] - d[o + 5 + s * 2], d[o + 6 + t * 2] - d[o + 6 + s * 2]);
			}
			side /= 4f;
			float rx = (d[o + 3] + j.gx) / j.w, ry = (d[o + 4] + j.gy) / j.h;
			toUpright(rx, ry, j.turns, up);
			place(j, up[0], up[1], c);
			tmp[k++] = d[o];
			tmp[k++] = c[0];
			tmp[k++] = c[1];
			tmp[k++] = side / uh * (j.toView != null ? viewScaleY(j) : 1f);
			tmp[k++] = 0f;
		}
		float[] out = new float[k];
		System.arraycopy(tmp, 0, out, 0, k);
		return out;
	}

	/** Upright place -> what the game is given (the screen with ARCore, else upright). */
	private static void place(Job j, float ux, float uy, float[] out) {
		if (j.toView == null) {
			out[0] = ux;
			out[1] = uy;
			return;
		}
		float[] q = new float[2];
		toRaw(ux, uy, j.turns, q);
		float[] m = j.toView;
		out[0] = m[0] + q[0] * m[2] + q[1] * m[4];
		out[1] = m[1] + q[0] * m[3] + q[1] * m[5];
	}

	/** How much bigger things are on the screen than in the upright picture, top to bottom. */
	private static float viewScaleY(Job j) {
		float[] a = new float[2], b = new float[2];
		place(j, 0.5f, 0f, a);
		place(j, 0.5f, 1f, b);
		return (float) Math.hypot(b[0] - a[0], b[1] - a[1]);
	}
}
