using UnityEngine;
using UnityEngine.EventSystems;

namespace ArShooter
{
    /// <summary>
    /// Points the view. As in the camera mode, you aim by turning the phone (gyroscope):
    /// turn around and you see behind you, 360 degrees. Dragging a finger on the screen
    /// fine-tunes the aim, scaled by the sensitivity setting. Phones without a gyroscope,
    /// and the Unity editor, use dragging alone.
    /// </summary>
    public class PlayerLook : MonoBehaviour
    {
        public Camera Cam { get; private set; }
        public bool Aiming;

        bool gyro;
        bool calibrated;
        float baseYaw, dragYaw, dragPitch, recoil;

        public const float HipFov = 62f, AimFov = 38f;

        public static PlayerLook Create(Vector3 eye)
        {
            var go = new GameObject("Player");
            go.transform.position = eye;
            var look = go.AddComponent<PlayerLook>();
            var cam = go.AddComponent<Camera>();
            cam.fieldOfView = HipFov;
            cam.nearClipPlane = 0.05f;
            cam.farClipPlane = 120f;
            cam.clearFlags = CameraClearFlags.SolidColor;
            cam.backgroundColor = Ui.Hex(0xA9C3D3);
            go.AddComponent<AudioListener>();
            go.tag = "MainCamera";
            look.Cam = cam;
            look.gyro = SystemInfo.supportsGyroscope;
            if (look.gyro) Input.gyro.enabled = true;
            return look;
        }

        public void Recenter()
        {
            calibrated = false;
            dragYaw = dragPitch = recoil = 0f;
        }

        public void AddDrag(Vector2 pixels)
        {
            // same feel on every screen: count the drag in reference pixels (390 high)
            float k = GameSettings.Sensitivity / 60f * 0.25f * (Aiming ? 0.55f : 1f) * (390f / Screen.height);
            dragYaw += pixels.x * k;
            dragPitch = Mathf.Clamp(dragPitch + pixels.y * k, -80f, 80f);
        }

        public void Kick(float degrees) => recoil += degrees;

        void LateUpdate()
        {
            recoil = Mathf.Lerp(recoil, 0f, Time.deltaTime * 9f);
            Quaternion view;
            if (gyro)
            {
                var q = Input.gyro.attitude;
                var device = Quaternion.Euler(90f, 0f, 0f) * new Quaternion(q.x, q.y, -q.z, -q.w);
                if (!calibrated && q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w > 0.5f) // a real reading has arrived
                {
                    baseYaw = -device.eulerAngles.y; // whichever way you face at the start is "forward"
                    dragYaw = 0;
                    calibrated = true;
                }
                view = Quaternion.Euler(0f, baseYaw + dragYaw, 0f) * device * Quaternion.Euler(-(dragPitch + recoil), 0f, 0f);
            }
            else
            {
                view = Quaternion.Euler(-(dragPitch + recoil), dragYaw, 0f);
            }
            transform.rotation = view;
            Cam.fieldOfView = Mathf.Lerp(Cam.fieldOfView, Aiming ? AimFov : HipFov, Time.deltaTime * 14f);
        }
    }

    /// <summary>The empty part of the screen: dragging on it turns the view.</summary>
    public class LookPad : MonoBehaviour, IDragHandler
    {
        public PlayerLook Look;
        public void OnDrag(PointerEventData e) => Look.AddDrag(e.delta);
    }
}
