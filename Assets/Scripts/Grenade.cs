using UnityEngine;

namespace ArShooter
{
    /// <summary>A thrown grenade: bounces, then blows up after its fuse and hits every target near it.</summary>
    public class Grenade : MonoBehaviour
    {
        public const float Fuse = 2.2f;
        public const float BlastRadius = 4.5f;
        public System.Action<int> OnBlast; // number of targets it took out

        float explodeAt;
        static MaterialPropertyBlock block;

        public static Grenade Throw(Vector3 from, Vector3 direction)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Sphere);
            go.name = "Grenade";
            go.transform.position = from + direction * 0.6f;
            go.transform.localScale = Vector3.one * 0.14f;
            Paint(go, Ui.Hex(0x3E5A3A));
            var rb = go.AddComponent<Rigidbody>();
            rb.mass = 0.4f;
            var v = (direction + Vector3.up * 0.35f).normalized * 11f;
#if UNITY_6000_0_OR_NEWER
            rb.linearVelocity = v;
#else
            rb.velocity = v;
#endif
            var g = go.AddComponent<Grenade>();
            g.explodeAt = Time.time + Fuse;
            return g;
        }

        static void Paint(GameObject go, Color c)
        {
            var r = go.GetComponent<Renderer>();
            r.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
            if (block == null) block = new MaterialPropertyBlock();
            block.SetColor("_Color", c);
            r.SetPropertyBlock(block);
        }

        void Update()
        {
            if (Time.time < explodeAt) return;
            int count = 0;
            foreach (var col in Physics.OverlapSphere(transform.position, BlastRadius))
            {
                var part = col.GetComponent<TargetPart>();
                if (part != null && part.Owner != null && part.Owner.Alive)
                {
                    part.Owner.Hit(false);
                    count++;
                }
            }
            Sfx.Play(Sfx.I.Boom);
            Flash.Spawn(transform.position);
            OnBlast?.Invoke(count);
            Destroy(gameObject);
        }

        /// <summary>A short orange ball that grows and fades: the blast you see.</summary>
        class Flash : MonoBehaviour
        {
            float start;
            Renderer rend;

            public static void Spawn(Vector3 at)
            {
                var go = GameObject.CreatePrimitive(PrimitiveType.Sphere);
                Destroy(go.GetComponent<Collider>());
                go.transform.position = at;
                go.transform.localScale = Vector3.one * 0.3f;
                var f = go.AddComponent<Flash>();
                f.start = Time.time;
                f.rend = go.GetComponent<Renderer>();
                Paint(go, Ui.Accent);
            }

            void Update()
            {
                float t = (Time.time - start) / 0.35f;
                if (t >= 1f) { Destroy(gameObject); return; }
                transform.localScale = Vector3.one * Mathf.Lerp(0.3f, BlastRadius * 1.6f, t);
                block.SetColor("_Color", Color.Lerp(Ui.Accent, Ui.Hex(0xFFE2B0), t));
                rend.SetPropertyBlock(block);
            }
        }
    }
}
