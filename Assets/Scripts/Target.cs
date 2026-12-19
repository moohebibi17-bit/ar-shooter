using UnityEngine;

namespace ArShooter
{
    /// <summary>A body part the player can hit.</summary>
    public class TargetPart : MonoBehaviour
    {
        public Target Owner;
        public bool IsHead;
    }

    /// <summary>
    /// A training target shaped like the stick man the camera mode builds around a player.
    /// It rises, slides sideways around the player, then sinks away if not hit.
    /// </summary>
    public class Target : MonoBehaviour
    {
        public event System.Action<Target, bool> Killed; // bool = headshot
        public bool Alive { get; private set; } = true;

        Vector3 center;
        float radius, angle, angularSpeed, lifeEnd, born;
        const float RiseTime = 0.25f;

        static MaterialPropertyBlock block;

        public static Target Spawn(Vector3 playerPos, float angleDeg, float distance, float speed, float life)
        {
            var root = new GameObject("Target");
            var t = root.AddComponent<Target>();
            t.center = new Vector3(playerPos.x, 0, playerPos.z);
            t.radius = distance;
            t.angle = angleDeg;
            t.angularSpeed = speed / distance * Mathf.Rad2Deg; // metres per second -> degrees per second
            t.born = Time.time;
            t.lifeEnd = Time.time + life;

            var body = Part(root.transform, PrimitiveType.Capsule, new Vector3(0, 0.85f, 0), new Vector3(0.5f, 0.85f, 0.35f), Ui.Accent, false, t);
            Part(root.transform, PrimitiveType.Sphere, new Vector3(0, 1.88f, 0), Vector3.one * 0.36f, Ui.Hex(0xF2F4F5), true, t);
            body.name = "Body";
            t.Place();
            root.transform.localScale = new Vector3(1, 0.01f, 1);
            return t;
        }

        static GameObject Part(Transform parent, PrimitiveType type, Vector3 pos, Vector3 scale, Color color, bool head, Target owner)
        {
            var go = GameObject.CreatePrimitive(type);
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.transform.localScale = scale;
            var r = go.GetComponent<Renderer>();
            r.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
            r.receiveShadows = false;
            if (block == null) block = new MaterialPropertyBlock();
            block.SetColor("_Color", color);
            r.SetPropertyBlock(block);
            var part = go.AddComponent<TargetPart>();
            part.Owner = owner;
            part.IsHead = head;
            return go;
        }

        void Place()
        {
            var dir = Quaternion.Euler(0, angle, 0) * Vector3.forward;
            transform.position = center + dir * radius;
            transform.rotation = Quaternion.LookRotation(-dir); // face the player
        }

        void Update()
        {
            if (!Alive) return;
            angle += angularSpeed * Time.deltaTime;
            Place();
            float up = Mathf.Clamp01((Time.time - born) / RiseTime);
            float down = Mathf.Clamp01((lifeEnd - Time.time) / RiseTime);
            transform.localScale = new Vector3(1, Mathf.Max(0.01f, Mathf.Min(up, down)), 1);
            if (Time.time >= lifeEnd) Destroy(gameObject);
        }

        public void Hit(bool head)
        {
            if (!Alive) return;
            Alive = false;
            Killed?.Invoke(this, head);
            Destroy(gameObject);
        }
    }
}
