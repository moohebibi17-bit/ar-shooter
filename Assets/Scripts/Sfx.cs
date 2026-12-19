using UnityEngine;

namespace ArShooter
{
    /// <summary>
    /// Sounds made in code at start-up: no audio files, so the app stays small.
    /// Swap these for recorded sounds later if wanted.
    /// </summary>
    public class Sfx : MonoBehaviour
    {
        public static Sfx I { get; private set; }

        AudioSource source;
        public AudioClip Rifle, Pistol, Empty, Reload, Hit, Head, Boom, Click;

        public static void Create()
        {
            if (I != null) return;
            var go = new GameObject("Sfx");
            DontDestroyOnLoad(go);
            I = go.AddComponent<Sfx>();
            I.source = go.AddComponent<AudioSource>();
            I.source.playOnAwake = false;
            I.Build();
        }

        public static void Play(AudioClip clip, float volume = 1f)
        {
            if (I != null && clip != null) I.source.PlayOneShot(clip, volume);
        }

        const int Rate = 22050;

        void Build()
        {
            var rng = new System.Random(7);
            Rifle = Shot("rifle", 0.22f, 34f, 0.35f, rng);
            Pistol = Shot("pistol", 0.16f, 46f, 0.25f, rng);
            Boom = Shot("boom", 1.1f, 5f, 0.85f, rng);
            Empty = Tone("empty", 0.04f, 900f, 60f);
            Click = Tone("click", 0.03f, 1400f, 90f);
            Hit = Tone("hit", 0.07f, 1300f, 40f);
            Head = Tone("head", 0.12f, 1900f, 25f);
            Reload = Clicks("reload", rng);
        }

        /// <summary>A gunshot: a burst of noise that dies away, darker the larger 'body'.</summary>
        static AudioClip Shot(string name, float length, float decay, float body, System.Random rng)
        {
            int n = (int)(Rate * length);
            var d = new float[n];
            float low = 0;
            for (int i = 0; i < n; i++)
            {
                float t = (float)i / Rate;
                float noise = (float)(rng.NextDouble() * 2 - 1);
                low += (noise - low) * (1f - body); // simple low-pass: more body = deeper sound
                float env = Mathf.Exp(-t * decay);
                float thump = Mathf.Sin(2 * Mathf.PI * 70f * t) * Mathf.Exp(-t * 18f) * body;
                d[i] = Mathf.Clamp((low * 1.6f + thump) * env, -1f, 1f);
            }
            return Clip(name, d);
        }

        static AudioClip Tone(string name, float length, float freq, float decay)
        {
            int n = (int)(Rate * length);
            var d = new float[n];
            for (int i = 0; i < n; i++)
            {
                float t = (float)i / Rate;
                d[i] = Mathf.Sin(2 * Mathf.PI * freq * t) * Mathf.Exp(-t * decay) * 0.6f;
            }
            return Clip(name, d);
        }

        static AudioClip Clicks(string name, System.Random rng)
        {
            int n = (int)(Rate * 0.6f);
            var d = new float[n];
            foreach (float at in new[] { 0.02f, 0.38f, 0.48f })
            {
                int s = (int)(at * Rate);
                for (int i = 0; i < Rate * 0.04f && s + i < n; i++)
                    d[s + i] += (float)(rng.NextDouble() * 2 - 1) * Mathf.Exp(-i / (Rate * 0.006f)) * 0.7f;
            }
            return Clip(name, d);
        }

        static AudioClip Clip(string name, float[] data)
        {
            var c = AudioClip.Create(name, data.Length, 1, Rate, false);
            c.SetData(data, 0);
            return c;
        }
    }
}
