// Plays one remote player's voice from their head (16 kHz mu-law packets).
using UnityEngine;

namespace MonkeyGame
{
    public class VoiceStream : MonoBehaviour
    {
        const int Rate = 16000;
        readonly float[] _ring = new float[Rate]; // 1 s buffer
        int _read, _write, _count;
        readonly object _lock = new object();
        AudioSource _source;

        void Awake()
        {
            _source = gameObject.AddComponent<AudioSource>();
            _source.clip = AudioClip.Create("voice", Rate, 1, Rate, true, OnRead);
            _source.loop = true;
            _source.spatialBlend = 1f;
            _source.rolloffMode = AudioRolloffMode.Linear;
            _source.minDistance = 1.5f;
            _source.maxDistance = 40f;
            _source.volume = 1f;
            _source.Play();
        }

        public void Push(byte[] mulaw)
        {
            lock (_lock)
            {
                if (_count + mulaw.Length > _ring.Length) return; // too far behind: drop rather than lag
                for (int i = 0; i < mulaw.Length; i++)
                {
                    _ring[_write] = Voice.Decode[mulaw[i]];
                    _write = (_write + 1) % _ring.Length;
                }
                _count += mulaw.Length;
            }
        }

        void OnRead(float[] data)
        {
            lock (_lock)
            {
                for (int i = 0; i < data.Length; i++)
                {
                    if (_count > 0)
                    {
                        data[i] = _ring[_read];
                        _read = (_read + 1) % _ring.Length;
                        _count--;
                    }
                    else data[i] = 0f;
                }
            }
        }
    }
}
