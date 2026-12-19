// What the rest of the game needs from the local player, VR or PC.
using UnityEngine;

namespace MonkeyGame
{
    public abstract class PlayerBase : MonoBehaviour
    {
        public static PlayerBase I;

        public abstract Camera Camera { get; }
        public abstract bool IsVR { get; }
        public abstract Vector3 HandPosition(int i);
        public abstract Quaternion HandRotation(int i);
        /// <summary>The head pose other players see (tumbles while ragdolled).</summary>
        public abstract Vector3 HeadPosition { get; }
        public abstract Quaternion HeadRotation { get; }
        public abstract bool IsRagdolled { get; }
        public abstract void ToggleRagdoll();
        /// <summary>Someone punched us: v is the knockback in Unity coordinates.</summary>
        public abstract void ApplyHit(Vector3 v);
        public virtual void Haptic(int hand, float amplitude, float seconds) { }
    }
}
