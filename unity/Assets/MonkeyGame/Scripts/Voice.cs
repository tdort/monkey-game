// Voice chat (open mic): records your microphone, sends 16 kHz mu-law packets
// (40 ms each) while you talk. Same format as the Godot version.
using UnityEngine;

namespace MonkeyGame
{
    public class Voice : MonoBehaviour
    {
        public static Voice I;
        const int Rate = 16000;
        const int Packet = 640;
        const float TalkLevel = 0.012f;
        const float Hangover = 0.5f;

        public static readonly float[] Decode = BuildDecode();
        public bool talking;
        public bool micRunning;

        AudioClip _clip;
        int _micRate, _lastPos;
        float[] _buf = new float[48000];
        readonly float[] _pending = new float[Packet * 8];
        int _pendingCount;
        float _resamplePos, _quiet = 99f;
        byte _seq;

        public void Build()
        {
            I = this;
#if UNITY_ANDROID && !UNITY_EDITOR
            if (!UnityEngine.Android.Permission.HasUserAuthorizedPermission(UnityEngine.Android.Permission.Microphone))
            {
                var cb = new UnityEngine.Android.PermissionCallbacks();
                cb.PermissionGranted += p => StartMic();
                UnityEngine.Android.Permission.RequestUserPermission(UnityEngine.Android.Permission.Microphone, cb);
                return;
            }
#endif
            StartMic();
        }

        void StartMic()
        {
            if (micRunning || Microphone.devices.Length == 0) return;
            int min, max;
            Microphone.GetDeviceCaps(null, out min, out max);
            _micRate = (min == 0 && max == 0) ? Rate : Mathf.Clamp(Rate, min, max);
            _clip = Microphone.Start(null, true, 1, _micRate);
            _lastPos = 0;
            micRunning = _clip != null;
        }

        void Update()
        {
            if (!micRunning) return;
            int pos = Microphone.GetPosition(null);
            int total = _clip.samples;
            int count = (pos - _lastPos + total) % total;
            if (count == 0) return;
            if (_buf.Length < count) _buf = new float[count];
            var data = new float[count];
            _clip.GetData(data, _lastPos);
            _lastPos = pos;

            var net = Net.I;
            if (!GameSettings.Mic || net == null || net.state != Net.State.InRoom)
            {
                _pendingCount = 0;
                talking = false;
                return;
            }
            // resample to 16 kHz
            float step = (float)_micRate / Rate;
            float gain = GameSettings.MicGain;
            for (int i = 0; i < count; i++)
            {
                _resamplePos += 1f;
                if (_resamplePos >= step)
                {
                    _resamplePos -= step;
                    if (_pendingCount < _pending.Length) _pending[_pendingCount++] = Mathf.Clamp(data[i] * gain, -1f, 1f);
                }
            }
            while (_pendingCount >= Packet)
            {
                SendChunk();
                System.Array.Copy(_pending, Packet, _pending, 0, _pendingCount - Packet);
                _pendingCount -= Packet;
            }
        }

        void SendChunk()
        {
            float sum = 0f;
            for (int i = 0; i < Packet; i++) sum += _pending[i] * _pending[i];
            float rms = Mathf.Sqrt(sum / Packet);
            if (rms > TalkLevel) _quiet = 0f;
            else _quiet += (float)Packet / Rate;
            talking = _quiet < Hangover;
            if (!talking) return;
            var outp = new byte[2 + Packet];
            outp[0] = 1;
            outp[1] = _seq++;
            for (int i = 0; i < Packet; i++) outp[2 + i] = Encode(_pending[i]);
            Net.I.SendVoice(outp);
        }

        // --- G.711 mu-law ---
        public static byte Encode(float x)
        {
            int s = (int)(Mathf.Clamp(x, -1f, 1f) * 32635f);
            int sign = 0;
            if (s < 0) { s = -s; sign = 0x80; }
            s += 0x84;
            int exponent = 7;
            int mask = 0x4000;
            while (exponent > 0 && (s & mask) == 0) { exponent--; mask >>= 1; }
            int mantissa = (s >> (exponent + 3)) & 0x0f;
            return (byte)(~(sign | (exponent << 4) | mantissa) & 0xff);
        }

        static float[] BuildDecode()
        {
            var t = new float[256];
            for (int u0 = 0; u0 < 256; u0++)
            {
                int u = ~u0 & 0xff;
                int sign = u & 0x80;
                int exponent = (u >> 4) & 0x07;
                int mantissa = u & 0x0f;
                int s = (((mantissa << 3) + 0x84) << exponent) - 0x84;
                t[u0] = (sign != 0 ? -s : s) / 32768f;
            }
            return t;
        }
    }
}
