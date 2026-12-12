// HamFilm backend — LobbyRoom Durable Object
// Implements the WebSocket watch-party protocol (basemsg-* envelope)
// + binary voice relay ([0x10][4B session][2B seq][payload]) with persisted AES-GCM key.
import { verifyJwt, type JwtPayload } from './auth';

export interface Env {
  DB: D1Database;
  LOBBY: DurableObjectNamespace;
  JWT_SECRET: string;
  OTP_DEV_MODE?: string;
  APP_NAME?: string;
}

export interface LobbyUser {
  socketId: string;
  realId: string;
  userId: string;
  alias: string;
  icon: string;
  username: string;
  isCreator: boolean;
  ws: WebSocket | null;
  ready: boolean;
  micEnabled: boolean;
  session: number;
  lobbyCode: string;
  lastSeen: number;
  joinedAt: number;
}

interface VoiceCred {
  token: string;
  key: string; // base64 32-byte AES-256-GCM key
  expiresAt: number;
}

const MAX_USERS_DEFAULT = 8;
const VOICE_KEY_TTL_MS = 60 * 60 * 1000; // 60 min

function b64(buf: ArrayBuffer | Uint8Array): string {
  const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

export class LobbyRoom {
  private state: DurableObjectState;
  private env: Env;
  private users: Map<string, LobbyUser> = new Map();
  private socketIds: Map<WebSocket, string> = new Map();
  private lobbyCode = '';
  private lobbyType = 'movie';
  private creatorSocketId: string | null = null;
  private creatorRealId: string | null = null;
  private closed = false;

  // Playback state
  private currentUrl: string | null = null;
  private currentMode = 'link';
  private playing = false;
  private currentTime = 0;
  private updatedAt = 0;
  private musicMeta: Record<string, unknown> | null = null;
  private sharedFileName: string | null = null;
  private nextSession = 1;
  private voiceCred: VoiceCred | null = null;
  private hydrated = false;

  constructor(state: DurableObjectState, env: Env) {
    this.state = state;
    this.env = env;
    this.state.blockConcurrencyWhile(async () => {
      this.lobbyCode = (await this.state.storage.get<string>('code')) || '';
      this.lobbyType = (await this.state.storage.get<string>('lobbyType')) || 'movie';
      const pb = await this.state.storage.get<{
        url?: string;
        mode?: string;
        currentTime?: number;
        playing?: boolean;
        updatedAt?: number;
        sharedFileName?: string | null;
      }>('playback');
      if (pb) {
        this.currentUrl = pb.url || null;
        this.currentMode = pb.mode || 'link';
        this.currentTime = Number(pb.currentTime || 0);
        this.playing = !!pb.playing;
        this.updatedAt = Number(pb.updatedAt || 0);
        this.sharedFileName = pb.sharedFileName || null;
      }
      if (this.playing && (!Number.isFinite(this.updatedAt) || this.updatedAt <= 0 || this.updatedAt > Date.now())) {
        this.updatedAt = Date.now();
      }
      this.musicMeta = (await this.state.storage.get<Record<string, unknown>>('musicMeta')) || null;
      this.creatorRealId = (await this.state.storage.get<string>('creator')) || null;
      this.voiceCred = (await this.state.storage.get<VoiceCred>('voiceCred')) || null;
      const closed = await this.state.storage.get<number>('closed');
      this.closed = !!closed;
    });
  }

  async fetch(request: Request): Promise<Response> {
    try {
      return await this.handle(request);
    } catch (e) {
      console.error('DO ERROR:', e instanceof Error ? e.stack : String(e));
      return new Response('DO error: ' + (e instanceof Error ? e.message : String(e)), { status: 500 });
    }
  }

  private async handle(request: Request): Promise<Response> {
    const url = new URL(request.url);
    if ((url.pathname === '/ws' || url.pathname === '/lobby/ws') && request.headers.get('Upgrade') === 'websocket') {
      return this.handleUpgrade(request);
    }
    if (url.pathname === '/close') {
      this.broadcast({ type: 'basemsg-close-lobby', state: 1 }, null);
      this.closed = true;
      await this.state.storage.put('closed', 1);
      for (const u of this.users.values()) {
        try { u.ws?.close(1000, 'lobby closed'); } catch { /* noop */ }
      }
      this.users.clear();
      this.socketIds.clear();
      return new Response('closed');
    }
    if (url.pathname === '/info') {
      this.hydrate();
      const joined = Array.from(this.users.values()).filter((u) => u.session > 0);
      return new Response(
        JSON.stringify({
          code: this.lobbyCode,
          type: this.lobbyType,
          users: joined.length,
          closed: this.closed,
          userList: joined.map((u) => ({ user_id: u.userId, alias: u.alias, username: u.username, icon: u.icon })),
        }),
        { headers: { 'Content-Type': 'application/json' } }
      );
    }
    return new Response('not found', { status: 404 });
  }

  private handleUpgrade(request: Request): Response {
    this.hydrate();
    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];
    const socketId = 's_' + crypto.randomUUID().slice(0, 13);
    const token = new URL(request.url).searchParams.get('token') || '';
    const user: LobbyUser = {
      socketId,
      realId: '',
      userId: '',
      alias: '',
      icon: '',
      username: '',
      isCreator: false,
      ws: server,
      ready: false,
      micEnabled: false,
      session: 0,
      lobbyCode: '',
      lastSeen: Date.now(),
      joinedAt: 0,
    };
    this.users.set(socketId, user);
    this.socketIds.set(server, socketId);
    this.hydrated = true;

    for (const x of this.users.values()) {
      if (x.session >= this.nextSession) this.nextSession = x.session + 1;
    }

    server.serializeAttachment({
      socketId,
      realId: '',
      userId: '',
      alias: '',
      icon: '',
      username: '',
      isCreator: false,
      ready: false,
      micEnabled: false,
      session: 0,
      lobbyCode: '',
      joinedAt: 0,
    });
    this.state.acceptWebSocket(server);
    void this.ensureHousekeepingAlarm();

    if (token) {
      void this.tryVerify(socketId, token);
    }
    return new Response(null, { status: 101, webSocket: client });
  }

  private hydrate(): void {
    if (this.hydrated) return;
    for (const ws of this.state.getWebSockets()) {
      try {
        const a = ws.deserializeAttachment() as Partial<LobbyUser> | null;
        if (!a?.socketId) continue;
        const existing = this.users.get(a.socketId);
        if (existing) {
          existing.ws = ws;
          this.socketIds.set(ws, a.socketId);
          continue;
        }
        this.users.set(a.socketId, {
          socketId: a.socketId,
          realId: a.realId || '',
          userId: a.realId || '',
          alias: a.alias || '',
          icon: a.icon || '',
          username: a.username || '',
          isCreator: !!a.isCreator,
          ws,
          ready: !!a.ready,
          micEnabled: !!a.micEnabled,
          session: a.session || 0,
          lobbyCode: a.lobbyCode || '',
          lastSeen: Date.now(),
          joinedAt: a.joinedAt || 0,
        });
        this.socketIds.set(ws, a.socketId);
        if (a.isCreator && !this.creatorSocketId) this.creatorSocketId = a.socketId;
        if ((a.session || 0) >= this.nextSession) this.nextSession = (a.session || 0) + 1;
      } catch {
        /* skip broken socket */
      }
    }
    this.hydrated = true;
  }

  private persistUser(u: LobbyUser): void {
    try {
      u.ws?.serializeAttachment({
        socketId: u.socketId,
        realId: u.realId,
        userId: u.userId,
        alias: u.alias,
        icon: u.icon,
        username: u.username,
        isCreator: u.isCreator,
        ready: u.ready,
        micEnabled: u.micEnabled,
        session: u.session,
        lobbyCode: u.lobbyCode,
        joinedAt: u.joinedAt,
      });
    } catch {
      /* noop */
    }
  }

  private async tryVerify(socketId: string, token: string): Promise<void> {
    const u = this.users.get(socketId);
    if (!u || u.realId) return;
    const payload = await verifyJwt(token, this.env.JWT_SECRET);
    if (!payload) {
      this.send(socketId, { type: 'verify-result', state: 0, msg: 'invalid token' });
      try { u.ws?.close(4001, 'invalid token'); } catch { /* noop */ }
      return;
    }
    u.realId = payload.real_id || payload.sub;
    u.userId = u.realId;
    u.username = payload.email || payload.phone || u.realId;
    if (payload.lobby_code) this.lobbyCode = payload.lobby_code;
    if (payload.lobby_type) this.lobbyType = payload.lobby_type;
    if (payload.is_creator) {
      u.isCreator = true;
      this.creatorSocketId = socketId;
      this.creatorRealId = u.realId;
    }
    await this.state.storage.put('code', this.lobbyCode);
    await this.state.storage.put('lobbyType', this.lobbyType);
    if (u.isCreator) await this.state.storage.put('creator', u.realId);
    this.persistUser(u);
    this.send(socketId, { type: 'verify-result', state: 1, msg: 'ok' });
  }

  private send(socketId: string, obj: Record<string, unknown>): void {
    const u = this.users.get(socketId);
    if (!u?.ws || u.ws.readyState !== WebSocket.OPEN) return;
    try {
      u.ws.send(JSON.stringify(obj));
    } catch {
      /* noop */
    }
  }

  private sendTo(obj: Record<string, unknown>, exceptSocketId: string | null, lobby?: string): void {
    for (const [sid, u] of this.users) {
      if (exceptSocketId && sid === exceptSocketId) continue;
      if (lobby !== undefined && lobby !== null && (u.lobbyCode || '') !== lobby) continue;
      this.send(sid, obj);
    }
  }

  private broadcast(obj: Record<string, unknown>, exceptSocketId: string | null, lobby?: string): void {
    this.sendTo(obj, exceptSocketId, lobby);
  }

  private usersJson(lobby?: string): Array<Record<string, unknown>> {
    return Array.from(this.users.values())
      .filter((u) => u.session > 0 && (lobby === undefined || (u.lobbyCode || '') === lobby))
      .sort((a, b) => {
        if (a.isCreator !== b.isCreator) return a.isCreator ? -1 : 1;
        const ja = a.joinedAt || 0;
        const jb = b.joinedAt || 0;
        if (ja !== jb) return ja - jb;
        return a.socketId < b.socketId ? -1 : 1;
      })
      .map((u) => ({
        user_id: u.socketId,
        real_id: u.realId,
        alias: u.alias || u.username || 'کاربر',
        username: u.alias || u.username || 'نامشخص',
        icon: u.icon || '',
        is_creator: u.isCreator,
        mic_enabled: u.micEnabled,
        ready: u.ready,
      }));
  }

  private pushUsersList(lobby?: string): void {
    const list = this.usersJson(lobby);
    this.broadcast({ type: 'basemsg-lobby-users', state: 1, data: list }, null, lobby);
  }

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    this.hydrate();
    const socketId = this.socketIds.get(ws);
    if (!socketId) return;
    const u = this.users.get(socketId);
    if (!u) return;
    u.lastSeen = Date.now();

    if (message instanceof ArrayBuffer) {
      this.relayVoice(socketId, message);
      return;
    }

    let msg: Record<string, unknown>;
    try {
      msg = JSON.parse(message);
    } catch {
      return;
    }
    const type = String(msg.type || '');
    const data = msg.data;

    switch (type) {
      case 'ping': {
        this.send(socketId, { type: 'pong', state: 1 });
        return;
      }

      case 'verify': {
        const token = typeof data === 'string' ? data : String(data ?? '');
        await this.tryVerify(socketId, token);
        return;
      }

      case 'basemsg-join-to-lobby': {
        const lobbyToken = typeof data === 'string' ? data : JSON.stringify(data);
        const payload = await verifyJwt(lobbyToken, this.env.JWT_SECRET);
        if (!payload || payload.typ !== 'lobby') {
          this.send(socketId, { type: 'basemsg-join-to-lobby', state: 0, msg: 'invalid lobby token', data: null });
          return;
        }
        if (this.closed) {
          this.send(socketId, { type: 'basemsg-join-to-lobby', state: 0, msg: 'lobby closed', data: null });
          return;
        }
        const joinedCount = Array.from(this.users.values()).filter((x) => x.session > 0).length;
        if (joinedCount >= MAX_USERS_DEFAULT) {
          this.send(socketId, { type: 'basemsg-join-to-lobby', state: 0, msg: 'lobby full', data: null });
          return;
        }
        if (!u.realId) {
          u.realId = payload.real_id || payload.sub;
          u.userId = u.realId;
          u.username = payload.email || payload.phone || u.realId;
        }
        if (payload.lobby_code) this.lobbyCode = payload.lobby_code;
        if (payload.lobby_type) this.lobbyType = payload.lobby_type;
        u.isCreator = !!payload.is_creator || u.realId === this.creatorRealId;
        if (u.isCreator) {
          this.creatorSocketId = socketId;
          this.creatorRealId = u.realId;
          await this.state.storage.put('creator', u.realId);
        }
        await this.state.storage.put('code', this.lobbyCode);
        await this.state.storage.put('lobbyType', this.lobbyType);

        u.session = this.nextSession++;
        u.lobbyCode = payload.lobby_code || this.lobbyCode;
        u.joinedAt = Date.now();

        // Drop stale half-open sockets of the same user
        for (const [sid, other] of Array.from(this.users)) {
          if (sid !== socketId && other.realId && other.realId === u.realId && Date.now() - other.lastSeen > 30_000) {
            await this.removeUser(sid);
          }
        }

        this.persistUser(u);
        await this.ensureHousekeepingAlarm();

        this.send(socketId, {
          type: 'basemsg-join-to-lobby',
          state: 1,
          data: {
            code: this.lobbyCode,
            unit_socket_id: u.socketId,
            is_creator: u.isCreator,
            lobbyType: this.lobbyType,
            session: u.session,
          },
        });

        this.send(socketId, {
          type: 'basemsg-new-connection',
          data: {
            code: this.lobbyCode,
            unit_socket_id: u.socketId,
            creater: this.creatorSocketId || '',
            creater_fake_id: this.creatorRealId || '',
          },
        });

        this.pushUsersList(u.lobbyCode);

        this.send(socketId, {
          type: 'basemsg-playback-sync',
          state: 1,
          data: {
            vlink: this.currentUrl || '',
            mode: this.currentMode,
            playing: this.playing ? 'play' : 'pause',
            currentTime: this.playbackTime(),
            sharedFileName: this.sharedFileName || '',
          },
        });

        if (this.currentMode === 'music' && this.musicMeta) {
          this.send(socketId, { type: 'basemsg-music-metadata', data: this.musicMeta });
        }
        if (this.currentMode === 'shared' && this.sharedFileName) {
          this.send(socketId, { type: 'basemsg-change-mode', data: { mode: 'shared', fileName: this.sharedFileName } });
        }
        return;
      }

      case 'basemsg-alias': {
        const d0 = (data ?? {}) as { name?: string; icon?: string };
        const name = d0.name || '';
        u.alias = String(name).slice(0, 30) || 'کاربر';
        if (typeof d0.icon === 'string' && d0.icon) u.icon = String(d0.icon).slice(0, 40);
        this.persistUser(u);
        this.broadcast(
          {
            type: 'basemsg-alias',
            state: 1,
            user_id: u.socketId,
            data: { name: u.alias, icon: u.icon || '' },
          },
          null,
          u.lobbyCode
        );
        this.pushUsersList(u.lobbyCode);
        return;
      }

      case 'basemsg-chat': {
        const chatData = (data ?? {}) as { text?: string; to?: string | null; sticker?: string | null };
        const text = String(chatData.text ?? '').slice(0, 500);
        const to = chatData.to ?? null;
        const sticker = chatData.sticker ? String(chatData.sticker).slice(0, 100) : null;
        const payload = {
          type: 'basemsg-chat',
          state: 1,
          user_id: u.socketId,
          data: { text, to, ...(sticker ? { sticker } : {}) },
        };
        this.send(socketId, payload);
        this.sendTo(payload, socketId, u.lobbyCode);
        return;
      }

      case 'basemsg-change-vlink': {
        const d = (data ?? {}) as { nlink?: string; url?: string; type?: string; vcurrenttime?: number; name?: string };
        const url = d.nlink || d.url || '';
        const linkType = d.type || 'link';
        if (url) this.currentUrl = url;
        this.currentMode = ['aparat', 'shared', 'radio', 'webview'].includes(linkType) ? linkType : 'link';
        this.currentTime = this.saneTime(d.vcurrenttime ?? 0) ?? 0;
        this.playing = false;
        for (const x of this.users.values()) {
          x.ready = false;
          this.persistUser(x);
        }
        this.updatedAt = Date.now();
        this.persistPlayback();
        this.broadcast({ type: 'basemsg-change-vlink', state: 1, user_id: u.socketId, data: d }, null, u.lobbyCode);
        return;
      }

      case 'basemsg-change-mode': {
        const d = (data ?? {}) as { mode?: string; url?: string; fileName?: string };
        const mode = String(d.mode || 'link');
        if (mode !== this.currentMode) {
          this.currentMode = mode;
          this.currentTime = 0;
          this.playing = false;
          for (const x of this.users.values()) {
            x.ready = false;
            this.persistUser(x);
          }
          this.updatedAt = Date.now();
        }
        if (mode === 'shared' && d.fileName) this.sharedFileName = d.fileName;
        if ((mode === 'radio' || mode === 'webview' || mode === 'aparat') && d.url) this.currentUrl = d.url;
        this.persistPlayback();
        this.broadcast({ type: 'basemsg-change-mode', state: 1, user_id: u.socketId, data: d }, null, u.lobbyCode);
        return;
      }

      case 'basemsg-play-pause': {
        const isPlaying = data === 'play' || (data as { isPlaying?: boolean })?.isPlaying === true;
        this.playing = isPlaying;
        const pt = this.saneTime(msg.currentTime ?? (data as { currentTime?: number })?.currentTime);
        if (pt !== null) this.currentTime = pt;
        this.updatedAt = Date.now();
        this.broadcast(
          { type: 'basemsg-play-pause', user_id: u.socketId, data: isPlaying ? 'play' : 'pause', currentTime: this.currentTime },
          socketId,
          u.lobbyCode
        );
        this.persistPlayback();
        return;
      }

      case 'basemsg-click-bar': {
        const t = this.saneTime((data as { currentTime?: number })?.currentTime ?? 0);
        if (t === null) return;
        this.currentTime = t;
        this.updatedAt = Date.now();
        this.broadcast({ type: 'basemsg-click-bar', user_id: u.socketId, data: { currentTime: t } }, socketId, u.lobbyCode);
        this.persistPlayback();
        return;
      }

      case 'basemsg-music-metadata': {
        const d = (data ?? {}) as Record<string, unknown>;
        this.musicMeta = d;
        this.currentMode = 'music';
        if (typeof d.audioUrl === 'string' && d.audioUrl) this.currentUrl = d.audioUrl;
        this.currentTime = 0;
        this.playing = false;
        this.updatedAt = Date.now();
        await this.state.storage.put('musicMeta', d);
        this.persistPlayback();
        this.broadcast({ type: 'basemsg-music-metadata', state: 1, user_id: u.socketId, data: d }, null, u.lobbyCode);
        return;
      }

      case 'basemsg-mic-status': {
        const enabled = !!(data as { enabled?: boolean })?.enabled;
        u.micEnabled = enabled;
        this.persistUser(u);
        this.broadcast({ type: 'basemsg-mic-status', state: 1, user_id: u.socketId, data: { enabled } }, null, u.lobbyCode);
        this.pushUsersList(u.lobbyCode);
        return;
      }

      case 'basemsg-player-ready': {
        u.ready = true;
        this.persistUser(u);
        const members = Array.from(this.users.values()).filter((x) => x.session > 0);
        const total = members.length;
        const ready = members.filter((x) => x.ready).length;
        this.broadcast({ type: 'basemsg-ready-status', data: { ready_count: ready, total_count: total } }, null, u.lobbyCode);
        if (total > 0 && ready >= total) {
          this.broadcast({ type: 'basemsg-all-ready', data: { ready_count: ready, total_count: total } }, null, u.lobbyCode);
        }
        return;
      }

      case 'basemsg-get-voice-token': {
        const cred = await this.ensureVoiceCred();
        this.send(socketId, {
          type: 'basemsg-voice-token',
          state: 1,
          data: { token: cred.token, key: cred.key, expiresInSec: Math.round(VOICE_KEY_TTL_MS / 1000) },
          msg: 'ok',
        });
        return;
      }

      case 'basemsg-exit-lobby': {
        await this.removeUser(socketId);
        return;
      }

      case 'basemsg-close-lobby': {
        if (u.isCreator || u.realId === this.creatorRealId) {
          const closingLobby = u.lobbyCode || this.lobbyCode;
          this.broadcast({ type: 'basemsg-close-lobby', state: 1 }, null, closingLobby);
          this.closed = true;
          await this.state.storage.put('closed', 1);
          if (closingLobby) {
            void this.env.DB.prepare('UPDATE lobbies SET closed = 1 WHERE code = ?').bind(closingLobby).run().catch(() => {});
          }
          for (const [sid, uu] of Array.from(this.users)) {
            if ((uu.lobbyCode || '') !== closingLobby) continue;
            await this.creditWatchMinutes(uu);
            try { uu.ws?.close(1000, 'lobby closed'); } catch { /* noop */ }
            if (uu.ws) this.socketIds.delete(uu.ws);
            this.users.delete(sid);
          }
        }
        return;
      }

      case 'basemsg-kick-user': {
        if (u.isCreator || u.realId === this.creatorRealId) {
          const target = String((data as { user_id?: string })?.user_id || '');
          if (target && this.users.has(target)) {
            this.send(target, { type: 'basemsg-close-lobby', state: 1, msg: 'kicked' });
            await this.removeUser(target);
          }
        }
        return;
      }

      case 'close-socket-connection': {
        await this.removeUser(socketId);
        return;
      }

      default:
        return;
    }
  }

  private playbackTime(): number {
    if (!this.playing) return this.currentTime;
    const deltaMs = Math.min(Math.max(0, Date.now() - (this.updatedAt || Date.now())), 86_400_000);
    const t = this.currentTime + deltaMs / 1000;
    return Number.isFinite(t) && t >= 0 ? t : this.currentTime;
  }

  private saneTime(t: unknown): number | null {
    const n = Number(t);
    return Number.isFinite(n) && n >= 0 && n <= 86_400 ? n : null;
  }

  private persistPlayback(): void {
    void this.state.storage
      .put('playback', {
        url: this.currentUrl ?? '',
        mode: this.currentMode,
        currentTime: this.currentTime,
        playing: this.playing,
        updatedAt: this.updatedAt,
        sharedFileName: this.sharedFileName,
      })
      .catch(() => {});
  }

  private async ensureVoiceCred(): Promise<VoiceCred> {
    const now = Date.now();
    if (this.voiceCred && this.voiceCred.expiresAt > now + 60_000) return this.voiceCred;
    const rawKey = crypto.getRandomValues(new Uint8Array(32));
    this.voiceCred = {
      token: 'vt_' + crypto.randomUUID(),
      key: b64(rawKey),
      expiresAt: now + VOICE_KEY_TTL_MS,
    };
    await this.state.storage.put('voiceCred', this.voiceCred);
    return this.voiceCred;
  }

  // Binary voice frame: [1B type=0x10][4B BE senderSession][2B BE seq][payload]
  private relayVoice(socketId: string, frame: ArrayBuffer): void {
    const u = this.users.get(socketId);
    if (!u || !u.session) return;
    if (frame.byteLength < 7) return;
    const bytes = new Uint8Array(frame);
    if (bytes[0] !== 0x10) return;

    const dv = new DataView(frame);
    dv.setUint32(1, u.session, false);
    this.sendToBinary(frame, socketId, u.lobbyCode);
  }

  private sendToBinary(frame: ArrayBuffer, exceptSocketId: string | null, lobby?: string): void {
    for (const [sid, u] of this.users) {
      if (sid === exceptSocketId || !u.session) continue;
      if (lobby !== undefined && lobby !== null && (u.lobbyCode || '') !== lobby) continue;
      if (u.ws && u.ws.readyState === WebSocket.OPEN) {
        try { u.ws.send(frame); } catch { /* noop */ }
      }
    }
  }

  private async creditWatchMinutes(u: LobbyUser): Promise<void> {
    if (!u.realId || !u.joinedAt) return;
    const mins = Math.floor((Date.now() - u.joinedAt) / 60_000);
    if (mins < 1 || mins > 720) return;
    try {
      await this.env.DB.prepare(
        `INSERT INTO user_stats (user_id, total_minutes, updated_at) VALUES (?, ?, ?)
         ON CONFLICT(user_id) DO UPDATE SET total_minutes = user_stats.total_minutes + excluded.total_minutes, updated_at = excluded.updated_at`
      )
        .bind(u.realId, mins, Math.floor(Date.now() / 1000))
        .run();
    } catch {
      /* best effort */
    }
  }

  private async removeUser(socketId: string): Promise<void> {
    this.hydrate();
    const u = this.users.get(socketId);
    if (!u) return;
    await this.creditWatchMinutes(u);
    if (u.ws) this.socketIds.delete(u.ws);
    this.users.delete(socketId);
    try { u.ws?.close(1000, 'exit'); } catch { /* noop */ }

    const goneLobby = u.lobbyCode || '';
    const remaining = this.usersJson(goneLobby).map((x) => ({
      user_id: x.user_id,
      real_id: x.real_id,
      username: x.username,
      email: x.username,
    }));
    this.broadcast({ type: 'basemsg-exit-lobby', data: remaining }, null, goneLobby);
    this.pushUsersList(goneLobby);

    if (socketId === this.creatorSocketId) {
      const sameUser = Array.from(this.users.values()).find((x) => x.realId === u.realId);
      if (sameUser) {
        sameUser.isCreator = true;
        this.creatorSocketId = sameUser.socketId;
        this.persistUser(sameUser);
      } else {
        this.creatorSocketId = null;
      }
    }
    await this.ensureHousekeepingAlarm();
  }

  private async ensureHousekeepingAlarm(): Promise<void> {
    if (this.closed) return;
    const existing = await this.state.storage.getAlarm();
    if (!existing) {
      await this.state.storage.setAlarm(Date.now() + 60_000);
    }
  }

  async alarm(): Promise<void> {
    this.hydrate();
    const now = Date.now();
    for (const [sid, u] of Array.from(this.users)) {
      if (u.session === 0 && now - (u.joinedAt || u.lastSeen || now) > 120_000) {
        await this.removeUser(sid);
        continue;
      }
      if (u.session > 0 && now - u.lastSeen > 30 * 60_000) {
        await this.removeUser(sid);
      }
    }
    if (this.users.size > 0) {
      await this.state.storage.setAlarm(Date.now() + 60_000);
    } else if (!this.closed) {
      this.closed = true;
      await this.state.storage.put('closed', 1);
      if (this.lobbyCode) {
        void this.env.DB.prepare('UPDATE lobbies SET closed = 1 WHERE code = ?').bind(this.lobbyCode).run().catch(() => {});
      }
    }
  }

  async webSocketClose(ws: WebSocket): Promise<void> {
    this.hydrate();
    const socketId = this.socketIds.get(ws);
    if (socketId) {
      this.socketIds.delete(ws);
      await this.removeUser(socketId);
    }
  }

  async webSocketError(ws: WebSocket): Promise<void> {
    this.hydrate();
    const socketId = this.socketIds.get(ws);
    if (socketId) {
      this.socketIds.delete(ws);
      await this.removeUser(socketId);
    }
  }
}
