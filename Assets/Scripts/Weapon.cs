using UnityEngine;

namespace ArShooter
{
    /// <summary>What a gun can do. The battle royale will drop more of these as loot.</summary>
    public class WeaponDef
    {
        public string Name;
        public int MagSize;
        public int StartReserve;
        public float ShotsPerSecond;
        public bool Automatic;
        public float Damage;
        public float Recoil;        // degrees the view kicks up per shot
        public float Spread;        // degrees of random spread, hip fire
        public float ReloadSeconds;
        public System.Func<AudioClip> Sound;

        public static WeaponDef Rifle() => new WeaponDef
        {
            Name = "رشاش", MagSize = 30, StartReserve = 90, ShotsPerSecond = 10, Automatic = true,
            Damage = 25, Recoil = 0.9f, Spread = 1.6f, ReloadSeconds = 2.0f, Sound = () => Sfx.I.Rifle,
        };

        public static WeaponDef Pistol() => new WeaponDef
        {
            Name = "مسدس", MagSize = 12, StartReserve = 36, ShotsPerSecond = 5, Automatic = false,
            Damage = 34, Recoil = 1.6f, Spread = 1.0f, ReloadSeconds = 1.4f, Sound = () => Sfx.I.Pistol,
        };
    }

    /// <summary>One gun the player carries, with its bullets.</summary>
    public class Weapon
    {
        public readonly WeaponDef Def;
        public int Mag;
        public int Reserve;
        public bool Reloading { get; private set; }
        float reloadDone;
        float nextShot;

        public Weapon(WeaponDef def)
        {
            Def = def;
            Mag = def.MagSize;
            Reserve = def.StartReserve;
        }

        public bool CanFire(float now) => !Reloading && Mag > 0 && now >= nextShot;

        public void OnFired(float now)
        {
            Mag--;
            nextShot = now + 1f / Def.ShotsPerSecond;
        }

        public bool StartReload(float now)
        {
            if (Reloading || Mag == Def.MagSize || Reserve == 0) return false;
            Reloading = true;
            reloadDone = now + Def.ReloadSeconds;
            return true;
        }

        public void CancelReload() => Reloading = false;

        public void Tick(float now)
        {
            if (!Reloading || now < reloadDone) return;
            int take = Mathf.Min(Def.MagSize - Mag, Reserve);
            Mag += take;
            Reserve -= take;
            Reloading = false;
        }
    }
}
