// WebSocket connection to the Monkey Game server. Same protocol as the Godot
// version, so Unity and Godot players share rooms.
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Net.WebSockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using UnityEngine;

namespace MonkeyGame
{
    public class Net : MonoBehaviour
    {
        public static Net I;

        public enum State { Offline, Connecting, Connected, InRoom }

        const float SendRate = 20f;
        const float ConnectTimeout = 8f;
        const float HeartbeatInterval = 5f;
        const float DeadAfter = 15f;
        const int MaxRejoinTries = 10;

        public string serverUrl = ServerConfig.Url;
        public State state = State.Offline;
        public int myId = -1;
        public string room = "";
        public int playerCount;
        public int maxPlayers = 10;
        public string status = "NOT CONNECTED";

        public event Action StatusChanged;
        public event Action<Dictionary<string, object>> PlayerJoined;
        public event Action<Dictionary<string, object>> PlayerUpdated;
        public event Action<int> PlayerLeft;
        public event Action<List<object>> StatesReceived;
        public event Action RoomChanged;
        public event Action<int, byte[]> VoiceReceived;
        public event Action<int, Vector3> HitReceived; // from id, knockback in Unity coordinates

        class Incoming { public string text; public byte[] data; public bool closed; public bool opened; }

        readonly ConcurrentQueue<Incoming> _inbox = new ConcurrentQueue<Incoming>();
        readonly ConcurrentQueue<KeyValuePair<byte[], bool>> _outbox = new ConcurrentQueue<KeyValuePair<byte[], bool>>();
        ClientWebSocket _ws;
        CancellationTokenSource _cts;
        string _wantedRoom = "";
        float _connectTime, _sendTimer, _heartbeat, _sinceRx, _rejoinTimer = -1f;
        int _rejoinTries;
        bool _hadRoom;
        int _generation;

        void Awake() { I = this; }

        void OnDestroy() { Close(); }

        // --- Public ---------------------------------------------------------

        public void Join(string code)
        {
            code = code.Trim().ToUpperInvariant();
            if (code.Length == 0) { SetStatus("TYPE A CODE FIRST"); return; }
            if (string.IsNullOrEmpty(serverUrl)) { SetStatus("NO SERVER SET"); return; }
            _wantedRoom = code;
            _rejoinTries = 0;
            _hadRoom = false;
            if (state == State.Offline) Open();
            else if (state != State.Connecting) SendJoin();
        }

        public void Leave()
        {
            _wantedRoom = "";
            _rejoinTimer = -1f;
            if (state == State.InRoom || state == State.Connected) SendJson(new Dictionary<string, object> { { "t", "leave" } });
            Close();
            Reset("NOT CONNECTED");
        }

        public void SendProfile()
        {
            if (state != State.InRoom) return;
            Color c = GameSettings.FurColor;
            SendJson(new Dictionary<string, object> {
                { "t", "profile" }, { "name", GameSettings.Name },
                { "color", new List<object> { c.r, c.g, c.b } }, { "acc", GameSettings.Accessory } });
        }

        /// <summary>We punched someone: v is their knockback in Unity coordinates.</summary>
        public void SendHit(int target, Vector3 v)
        {
            if (state != State.InRoom) return;
            Vector3 g = Coords.ToGodot(v);
            SendJson(new Dictionary<string, object> {
                { "t", "hit" }, { "target", target },
                { "v", new List<object> { Math.Round(g.x, 2), Math.Round(g.y, 2), Math.Round(g.z, 2) } } });
        }

        public void SendVoice(byte[] packet)
        {
            if (state == State.InRoom) _outbox.Enqueue(new KeyValuePair<byte[], bool>(packet, false));
        }

        // --- Connection -----------------------------------------------------

        void Open()
        {
            Close();
            _ws = new ClientWebSocket();
            _cts = new CancellationTokenSource();
            state = State.Connecting;
            _connectTime = 0f;
            SetStatus("CONNECTING...");
            int gen = ++_generation;
            var ws = _ws;
            var token = _cts.Token;
            Task.Run(async () =>
            {
                try
                {
                    await ws.ConnectAsync(new Uri(serverUrl), token);
                    if (gen != _generation) return;
                    _inbox.Enqueue(new Incoming { opened = true });
                    _ = SendLoop(ws, token, gen);
                    await ReceiveLoop(ws, token, gen);
                }
                catch (Exception)
                {
                    if (gen == _generation) _inbox.Enqueue(new Incoming { closed = true });
                }
            });
        }

        async Task SendLoop(ClientWebSocket ws, CancellationToken token, int gen)
        {
            try
            {
                while (!token.IsCancellationRequested && ws.State == WebSocketState.Open && gen == _generation)
                {
                    KeyValuePair<byte[], bool> item;
                    if (_outbox.TryDequeue(out item))
                    {
                        await ws.SendAsync(new ArraySegment<byte>(item.Key),
                            item.Value ? WebSocketMessageType.Text : WebSocketMessageType.Binary, true, token);
                    }
                    else
                    {
                        await Task.Delay(5, token);
                    }
                }
            }
            catch (Exception) { }
        }

        async Task ReceiveLoop(ClientWebSocket ws, CancellationToken token, int gen)
        {
            var buffer = new byte[65536];
            var msg = new System.IO.MemoryStream();
            while (ws.State == WebSocketState.Open && !token.IsCancellationRequested)
            {
                var result = await ws.ReceiveAsync(new ArraySegment<byte>(buffer), token);
                if (result.MessageType == WebSocketMessageType.Close) break;
                msg.Write(buffer, 0, result.Count);
                if (!result.EndOfMessage) continue;
                byte[] bytes = msg.ToArray();
                msg.SetLength(0);
                if (gen != _generation) return;
                if (result.MessageType == WebSocketMessageType.Text)
                    _inbox.Enqueue(new Incoming { text = Encoding.UTF8.GetString(bytes) });
                else
                    _inbox.Enqueue(new Incoming { data = bytes });
            }
            if (gen == _generation) _inbox.Enqueue(new Incoming { closed = true });
        }

        void Close()
        {
            _generation++;
            Incoming dummy;
            while (_inbox.TryDequeue(out dummy)) { }
            KeyValuePair<byte[], bool> d2;
            while (_outbox.TryDequeue(out d2)) { }
            if (_cts != null) { _cts.Cancel(); _cts = null; }
            if (_ws != null)
            {
                var ws = _ws;
                _ws = null;
                Task.Run(async () =>
                {
                    try { await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None); }
                    catch (Exception) { }
                    ws.Dispose();
                });
            }
        }

        void Update()
        {
            float dt = Time.unscaledDeltaTime;
            if (_rejoinTimer >= 0f)
            {
                _rejoinTimer -= dt;
                if (_rejoinTimer < 0f && _wantedRoom.Length > 0) Open();
            }
            if (state == State.Offline) return;

            if (state == State.Connecting)
            {
                _connectTime += dt;
                if (_connectTime > ConnectTimeout) { Close(); ConnectionLost("CAN'T REACH SERVER"); return; }
            }

            Incoming m;
            while (_inbox.TryDequeue(out m))
            {
                _sinceRx = 0f;
                if (m.opened)
                {
                    state = State.Connected;
                    _heartbeat = HeartbeatInterval;
                    SetStatus("CONNECTED");
                    SendJoin();
                }
                else if (m.closed)
                {
                    bool wasConnecting = state == State.Connecting;
                    Close();
                    ConnectionLost(wasConnecting ? "CAN'T REACH SERVER" : "DISCONNECTED");
                    return;
                }
                else if (m.text != null)
                {
                    var d = Json.Parse(m.text) as Dictionary<string, object>;
                    if (d != null) Handle(d);
                }
                else if (m.data != null && m.data.Length > 6 && m.data[0] == 1 && state == State.InRoom)
                {
                    int from = BitConverter.ToInt32(m.data, 1);
                    var payload = new byte[m.data.Length - 6];
                    Array.Copy(m.data, 6, payload, 0, payload.Length);
                    if (VoiceReceived != null) VoiceReceived(from, payload);
                }
            }

            if (state == State.Connected || state == State.InRoom)
            {
                _sinceRx += dt;
                if (_sinceRx > DeadAfter) { Close(); ConnectionLost("CONNECTION LOST"); return; }
                _heartbeat -= dt;
                if (_heartbeat <= 0f)
                {
                    _heartbeat = HeartbeatInterval;
                    SendJson(new Dictionary<string, object> { { "t", "ping" } });
                }
            }

            if (state == State.InRoom)
            {
                _sendTimer -= dt;
                if (_sendTimer <= 0f)
                {
                    _sendTimer = 1f / SendRate;
                    SendPose();
                }
            }
        }

        void ConnectionLost(string text)
        {
            Reset(text);
            if (_wantedRoom.Length == 0 || !_hadRoom) { _wantedRoom = ""; return; }
            if (_rejoinTries >= MaxRejoinTries)
            {
                _wantedRoom = "";
                SetStatus(text + " - TAP JOIN TO RETRY");
                return;
            }
            float delay = Mathf.Min(Mathf.Pow(2f, _rejoinTries), 15f);
            _rejoinTries++;
            _rejoinTimer = delay;
            SetStatus("RECONNECTING... (" + _rejoinTries + ")");
        }

        void Handle(Dictionary<string, object> msg)
        {
            string t = Json.Text(msg, "t");
            switch (t)
            {
                case "hello":
                    myId = (int)Json.Num(msg, "id", -1);
                    break;
                case "joined_room":
                    {
                        state = State.InRoom;
                        room = Json.Text(msg, "room");
                        myId = (int)Json.Num(msg, "you", myId);
                        maxPlayers = (int)Json.Num(msg, "max", 10);
                        _rejoinTries = 0;
                        _hadRoom = true;
                        if (RoomChanged != null) RoomChanged();
                        object po;
                        var players = msg.TryGetValue("players", out po) ? po as List<object> : null;
                        playerCount = players != null ? players.Count : 1;
                        if (players != null)
                        {
                            foreach (var p in players)
                            {
                                var info = p as Dictionary<string, object>;
                                if (info != null && (int)Json.Num(info, "id", -1) != myId && PlayerJoined != null) PlayerJoined(info);
                            }
                        }
                        object created;
                        bool wasCreated = msg.TryGetValue("created", out created) && created is bool && (bool)created;
                        SetStatus((wasCreated ? "CREATED " : "JOINED ") + room);
                        break;
                    }
                case "player_joined":
                    {
                        playerCount++;
                        object p;
                        if (msg.TryGetValue("player", out p) && p is Dictionary<string, object> && PlayerJoined != null)
                            PlayerJoined((Dictionary<string, object>)p);
                        SetStatus("IN ROOM " + room);
                        break;
                    }
                case "player_left":
                    playerCount = Mathf.Max(playerCount - 1, 1);
                    if (PlayerLeft != null) PlayerLeft((int)Json.Num(msg, "id", -1));
                    SetStatus("IN ROOM " + room);
                    break;
                case "player_updated":
                    {
                        object p;
                        if (msg.TryGetValue("player", out p) && p is Dictionary<string, object> && PlayerUpdated != null)
                            PlayerUpdated((Dictionary<string, object>)p);
                        break;
                    }
                case "states":
                    {
                        object p;
                        if (msg.TryGetValue("p", out p) && p is List<object> && StatesReceived != null)
                            StatesReceived((List<object>)p);
                        break;
                    }
                case "hit":
                    {
                        object vo;
                        var v = msg.TryGetValue("v", out vo) ? vo as List<object> : null;
                        if (v != null && v.Count == 3 && HitReceived != null)
                        {
                            var g = new Vector3((float)Json.Num(v[0]), (float)Json.Num(v[1]), (float)Json.Num(v[2]));
                            HitReceived((int)Json.Num(msg, "from", -1), Vector3.ClampMagnitude(Coords.FromGodot(g), 8f));
                        }
                        break;
                    }
                case "error":
                    _wantedRoom = "";
                    Close();
                    Reset(Json.Text(msg, "msg", "ERROR"));
                    break;
            }
        }

        void SendJoin()
        {
            Color c = GameSettings.FurColor;
            SendJson(new Dictionary<string, object> {
                { "t", "join" }, { "v", ServerConfig.ProtocolVersion }, { "room", _wantedRoom },
                { "name", GameSettings.Name }, { "color", new List<object> { c.r, c.g, c.b } }, { "acc", GameSettings.Accessory } });
            SetStatus("JOINING " + _wantedRoom + "...");
        }

        void SendPose()
        {
            var player = PlayerBase.I;
            if (player == null) return;
            var s = new List<object>(21);
            AppendPose(s, player.HeadPosition, player.HeadRotation);
            for (int i = 0; i < 2; i++) AppendPose(s, player.HandPosition(i), player.HandRotation(i));
            SendJson(new Dictionary<string, object> { { "t", "state" }, { "s", s } });
        }

        static void AppendPose(List<object> s, Vector3 p, Quaternion q)
        {
            Vector3 gp = Coords.ToGodot(p);
            Quaternion gq = Coords.ToGodot(q);
            s.Add(gp.x); s.Add(gp.y); s.Add(gp.z);
            s.Add(gq.x); s.Add(gq.y); s.Add(gq.z); s.Add(gq.w);
        }

        void SendJson(Dictionary<string, object> msg)
        {
            if (_ws == null) return;
            _outbox.Enqueue(new KeyValuePair<byte[], bool>(Encoding.UTF8.GetBytes(Json.Write(msg)), true));
        }

        void Reset(string text)
        {
            bool hadRoom = room.Length > 0;
            state = State.Offline;
            room = "";
            playerCount = 0;
            if (hadRoom && RoomChanged != null) RoomChanged();
            SetStatus(text);
        }

        void SetStatus(string text)
        {
            status = text;
            if (StatusChanged != null) StatusChanged();
        }
    }
}
