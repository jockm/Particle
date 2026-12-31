# Road to Multiuser Support for ParticleMan OS

This document outlines the architecture, data structures, login/authentication flows, OS-level isolation, and optional host/ThinServer integration needed to add **multiuser support** to **ParticleMan OS** (32-bit CPUs now, scaling cleanly to 64-bit)—including interactive login with an **optional default (auto-)login** mode.

> [!NOTE]
> **Design Principle, Naming & Scope:** ParticleMan OS is inspired by Unix, Linux, Windows, and others, without slavishly copying any one of them. Identifiers and config keys use `camelCase`. This document was drafted outside the ParticleMan OS repository, so kernel struct names, syscall signatures, and exact on-disk paths should be reconciled with the ParticleMan codebase. ThinServer (`thinsrv`) integration is kept optional and confined to Section 6.

---

## 1. Goals, Non-Goals & Threat Model

### Goals
- **Backwards-compatible default:** Existing single-user setups keep booting and working with zero friction via an **optional default login** (auto-login).
- **32-bit / 64-bit native design:** Use standard 32-bit unsigned identifiers (`uint32`), full-width integer timestamps (`uint64`), and clean data structures that scale naturally from 32-bit to 64-bit targets without artificial packing limits.
- **Proper multiuser separation:** Prevent accidental or unauthorized access between users' processes, files, home directories, terminals, and network/host sessions.
- **Pluggable authentication:** Support local passwords (salted memory-hard or iterated hash), optional key/token auth, optional ThinServer-delegated challenge-response auth, and optional auto-login for development or appliance deployments.
- **Graceful login/logout lifecycle:** Support interactive login on serial/virtual consoles, optional GUI/framebuffer login screens, `logout`, `become`, idle lock, and failed-login backoff.

### Non-Goals
- **Full POSIX/PAM complexity in Phase 1:** Avoid dynamic module loaders, NSS plugins, or sprawling ACL engines initially. Keep the core small, deterministic, and easy to audit.
- **Requiring host auth:** ParticleMan OS must be able to authenticate users completely standalone on local storage, with ThinServer/network auth strictly opt-in.

### Threat Model
- **Primary threats addressed:**
  - Unauthenticated local or LAN user accessing another user's files, processes, or sessions.
  - Password brute-force on console, GUI, or network login endpoints.
  - Privilege escalation via path traversal, symlink escapes, writable `.git` directories, or session hijacking.
  - Plaintext credential leaks in config files, logs, or packet captures.
- **Network transport:** Raw UDP is not encrypted; any remote authentication over an untrusted network should run over TLS/SSH/VPN or use challenge-response so raw passwords are never sent on the wire.

---

## 2. Core Identity Model

Use standard 32-bit unsigned IDs (forward-compatible with 64-bit architectures):

| Field | Type | Meaning |
| :--- | :--- | :--- |
| `userId` | `uint32` | User ID (`0` = `admin`/system, `1..=999` = reserved/services, `1000..=65533` = regular users, `65534`/`65535` or `0xFFFFFFFF` = `nobody`/invalid) |
| `groupId` | `uint32` | Primary Group ID (same numbering convention; `0` = `admin` group) |
| `groups` | `uint32[]` | Supplementary groups for shared hardware, devices, and projects |
| `userName` | UTF-8 string (`1..=32` chars, `[a-z0-9_-]`) | Canonical login name |
| `homeDir` | Path string | e.g., `/home/<userName>` or `/admin` (replaces the existing `work` directory with `home`) |
| `shell` | Path string | Default shell/init program launched after login |
| `flags` | `uint32` | Bitmask: `userDisabled` (`1 << 0`), `userNoPassword` (`1 << 1`), `userAdmin` (`1 << 2`), `userAutologinOk` (`1 << 3`) |
| `lastLoginAt` | `uint64` | Unix timestamp (seconds) of last successful login |

### On-Disk Account Store & OS API
Normal programs **do not** open the account or group files directly. Only the OS reads and writes them, and programs talk to a small, well-defined OS API. Because the OS mediates access, there is no need for a separate `shadow` file: each user's public metadata and credential hash live together in one record, and the API never returns secret fields to callers.

- `/os/config/accounts` — OS-only (`0600`, `admin:admin`), one tab-separated record per line (`#` comments allowed), using a standard **PHC string** for password hashes (self-describing algorithm, parameters, salt, and digest):
  ```text
  # userId	groupId	userName	homeDir	shell	flags	lastLoginAt	lastChangedAt	credential
  0	0	admin	/admin	/os/shell.mod	userAdmin	0	0	-
  1000	1000	alice	/home/alice	/os/shell.mod	userAutologinOk	1735689600	1735689600	$argon2id$v=19$m=65536,t=3,p=1$<salt>$<hash>
  ```
  Updates write a temporary file and rename it into place atomically.
- `/os/config/groups` — OS-only (`0600`, `admin:admin`), using the same tab-separated line format (one tiny parser handles both files):
  ```text
  # groupId	groupName	members
  0	admin	admin
  10	video	alice
  ```
- `/os/config/login.toml` — small, hand-edited boot and login policy file (matching `thinsrv.toml`):
  ```toml
  requireLogin = true
  defaultUser = "" # optional; empty disables auto-login
  allowAdminLogin = false
  maxLoginAttempts = 5
  lockoutSeconds = 30
  idleLogoutSeconds = 0 # 0 = disabled
  respawnAutoLoginOnLogout = false
  ```

#### Account & Auth OS API
- **Public read-only (any process; never returns credentials):**
  - `userById(userId)` / `userByName(userName)` → `userId`, `groupId`, `userName`, `homeDir`, `shell`, `flags`, `lastLoginAt`
  - `listUsers()` → public records only (may be restricted by policy)
  - `groupById(groupId)` / `groupByName(groupName)` → `groupId`, `groupName`, `members`
  - `groupsForUser(userId)` → `uint32[]`
- **Authentication & self-service:**
  - `verifyLogin(userName, password)` → ok/fail with generic error and rate limiting (wipes password buffer immediately)
  - `changePassword(currentPassword, newPassword)` → updates caller's own credential
- **Admin-only:**
  - `createUser(...)`, `updateUser(...)`, `removeUser(userId)`, `resetPassword(userId, newPassword)`
  - `createGroup(...)`, `updateGroup(...)`, `removeGroup(groupId)`

---

## 3. Login Flow & Optional Default Login

```mermaid
stateDiagram-v2
    [*] --> Boot
    Boot --> CheckConfig: Load /os/config/login.toml & /os/config/accounts (OS-only)
    CheckConfig --> AutoLogin: requireLogin == false OR defaultUser set
    CheckConfig --> LoginPrompt: requireLogin == true AND no defaultUser
    AutoLogin --> SessionActive: Set userId/groupId/homeDir/userName (audit log)
    LoginPrompt --> VerifyCreds: Submit userName + password
    VerifyCreds --> SessionActive: Valid credentials
    VerifyCreds --> Backoff: Invalid credentials (increment fail count)
    Backoff --> LoginPrompt: Delay / lockout expires
    SessionActive --> Locked: Idle timeout / explicit lock
    Locked --> VerifyCreds: Re-authenticate current user
    SessionActive --> LoginPrompt: logout (standard multiuser)
    SessionActive --> AutoLogin: logout (if respawnAutoLoginOnLogout)
```

### Modes of Operation
1. **Single-user / Legacy mode** (`requireLogin = false`, no `/os/config/accounts`):
   - Boots directly as `defaultUser` (or `admin` / `userId = 0` for legacy compatibility).
   - Zero behavioral change for existing ParticleMan OS workflows.
2. **Default login (auto-login) with multiuser enabled** (`defaultUser = "alice"`):
   - Boots directly into `alice` (`userId = 1000`, non-admin preferred).
   - Other users can still switch via `login`, `become <userName>`, or additional consoles/sessions.
   - Logging out drops back to a `login:` prompt by default (or re-runs auto-login when `respawnAutoLoginOnLogout = true` for kiosk/appliance setups).
3. **Strict multiuser mode** (`requireLogin = true`, no `defaultUser`):
   - Every console, GUI login session, or remote login must authenticate before a shell or user program spawns.
   - `defaultUser` cannot bypass authentication if `userDisabled` is set or the user does not exist.

### Login Surfaces
- **Console / TTY (serial or virtual):**
  - Disable echo while reading password input.
  - Zero password buffers immediately after hashing/comparison.
- **GUI / Framebuffer login screen (optional):**
  - Username field, masked password field (no copy/reveal by default), Sign In button, error/lockout status.
  - Supports switching active user sessions cleanly.

### Privilege Switching & Session Controls
- `logout` / `exit` from login shell — tears down user session, closes user-owned handles, clears terminal state, and returns to login prompt (or auto-login).
- `become [userName]` — authenticates target user (skips password when invoked by `admin`) and spawns a shell with target `userId`/`groupId`.
- `admin <cmd>` (later phase) — allowlisted privilege escalation with audit logging instead of handing out full `admin` shells.
- `whoami` / `id` — prints current `userName`, `userId`, `groupId`, and supplementary `groups`.
- `user` — account and password management command:
  - `user add <userName>` — creates account and `/home/<userName>`
  - `user edit <userName>` — updates home directory, shell, flags, or groups
  - `user remove <userName>` — removes account (optionally its home directory)
  - `user password [userName]` — changes caller's own password (requiring current password), or lets `admin` reset any user's password
  - `user list` — lists public account records via the OS API

---

## 4. Authentication & Credential Storage

### Password Hashing
On 32-bit (and later 64-bit) CPUs, choose a strong, standard KDF scaled to available RAM:
- **Preferred (sufficient RAM):** **Argon2id** (or **scrypt**) with a per-user random salt (at least 16 bytes) and tuned memory/time parameters.
- **Fallback (lower-RAM 32-bit targets):** **PBKDF2-HMAC-SHA256** with a high iteration count tuned to ~100–300 ms on target hardware.
- Always store the algorithm and parameters inside the PHC credential string in `/os/config/accounts` so deployments can transparently upgrade hashes at next login.
- Always use a **constant-time byte comparison** when verifying digests.

### Anti-Replay, Rate Limiting & Hygiene
- **Challenge nonce:** For any network/remote login, issue a fresh random nonce (16–32 bytes) bound to the connection/session with a short TTL (e.g., 15 s) and consume it on first use.
- **Rate limiting / backoff:** Track consecutive failures per `(source, userName)` with exponential delay (e.g., 1 s, 2 s, 4 s, capped) and temporary lockout after `maxLoginAttempts`.
- **Generic failure messages:** Return the same error (`Invalid username or password`) whether the user exists or not to prevent enumeration.
- **Zero secrets in memory/logs:** Explicitly wipe plaintext password buffers after verification, and never emit passwords, salts, hashes, or tokens to logs or debug traces.

### Non-Interactive / Key & Token Auth (Optional)
- Support public-key auth (e.g., Ed25519) or hashed API/device tokens for headless services, automation, and remote tools.

---

## 5. ParticleMan OS Kernel & Userspace Requirements

Adding users is meaningful only when the OS enforces identity boundaries across processes, files, and hardware:

### 5.1 Process Credentials & Execution
- Add `userId`, `groupId`, `effectiveUserId`, `effectiveGroupId`, `supplementaryGroups`, and `umask` to each process control block (PCB).
- Inherit credentials across process creation (`fork`/`spawn`).
- Check execute permissions before `exec`.
- Prefer explicit kernel syscalls or a small privileged login service over broad `setuid` support where possible.
- Restrict process signaling (`kill`), inspection/debugging, and priority changes so non-`admin` users can only affect their own processes.

### 5.2 Filesystem Ownership & Permissions
- Store `userId: uint32`, `groupId: uint32`, and `mode: uint32` (POSIX `rwx` for owner/group/other, plus sticky bit for `/temp`) in filesystem metadata.
- Enforce permission checks on every path operation:
  - `open` (read, write, create, truncate, append)
  - `stat`, `list` (directory read + execute/traverse)
  - `delete`, `rename` (parent directory write + sticky bit)
  - `mkdir`, `setMeta` (only owner or `admin` may `chown`/`chmod`)
- Standard directory permissions:
  - `/home/<userName>` — `0700` (or `0750`; existing `work` directory becomes `home`)
  - `/os/config/accounts` and `/os/config/groups` — `0600` (`admin:admin`, OS-only)
  - `/temp` — `1777` (sticky bit)
- Reject `..` traversal escapes and validate symlinks against permissions.

### 5.3 Per-User Environment, Terminals & IPC
- Initialize `USER`, `LOGNAME`, `HOME`, `SHELL`, and `PATH` on login, and set `cwd` to `homeDir` (falling back to `/` with a warning if missing).
- Track owning `userId` on each TTY/console/window session; reset scrollback and input buffers on logout so the next user cannot read prior output or inject input.
- Define access policy for shared hardware (framebuffer, audio, serial ports, raw network sockets, device nodes) via group membership (e.g., `video`, `audio`, `net`, `admin`).
- Scope IPC channels, named pipes, and shared memory segments by `userId`/`groupId`/`mode`.

---

## 6. Optional ThinServer (`thinsrv`) Integration

If ParticleMan OS connects to ThinServer for remote UI, files, consoles, or host-side git, ThinServer can be extended additively to be multiuser-aware. Note that **only ThinServer's own UDP wire layer** uses 16-bit aligned fields; ParticleMan OS itself stays 32/64-bit native.

| Area | Current ThinServer Behavior | Optional Multiuser Extension |
| :--- | :--- | :--- |
| Config (`src/config.rs`) | Per-IP `clients` entries (`rootDir`, `readOnly`, `maxSessions`, `git`) | Add optional `authRequired`, `defaultUser`, `maxSessionsPerUser`, and `users` table (off by default) |
| Leases (`src/policy/guard.rs`) | `SessionLease` keyed by `sessionId` and `ownerIp` | Attach `userId`, `userName`, `authenticated`; block cross-user session takeover on the same IP |
| Filesystem (`src/fs/sandbox.rs`) | Per-IP `FsSandbox` with root jail and unconditional `.git` block | Scope sandbox root per `(ip, userName)` while retaining `.git` blocking and symlink-escape checks |
| UI Input | `THINS_TYPE_INPUT` renders plaintext | Add a masked/password flag (`THINS_ELEM_FLAG_PASSWORD`) so GUI login fields do not echo or copy secrets |
| Console / FB / Git | One console/FB per session; git grants per IP | Gate `CONSOLE_ATTACH`, `FB_OPEN`, and `git` grants on authenticated user |
| 9P2000 (`src/ninep/server.rs`) | IP allowlist + `readOnly` | Map `Tauth`/`Tattach` `uname` to user lookup and per-user sandbox/read-only policy |
| Wire Auth (optional) | Bits `0..=12`, opcodes `0x00..=0x96`, errors `0..=17` used | Free slots exist: `THINS_CAP_AUTH` (`1 << 13`), opcodes `0xA0..=0xAF` (challenge-response), errors `18..=20` |

---

## 7. Phased Implementation Roadmap

### Phase 0: Design & Schema Lock
- Reconcile `userId`/`groupId` ranges, `userName` rules, the OS account/auth API, and `/os/config/accounts`, `/os/config/groups`, and `/os/config/login.toml` formats with the ParticleMan OS repository.
- Choose default KDF parameters (`Argon2id` / `scrypt` vs. `PBKDF2-HMAC-SHA256`) for target 32-bit hardware.
- Decide default login and logout behavior (`defaultUser`, `respawnAutoLoginOnLogout`).

### Phase 1: Identity Scaffolding & Optional Default Login (Non-Breaking)
- Add `userId`, `groupId`, `effectiveUserId`, `effectiveGroupId`, and `supplementaryGroups` to ParticleMan OS process structs.
- Implement the OS account/group store parser and read-only lookup API (`userById`, `userByName`, `listUsers`, `groupById`, `groupByName`, `groupsForUser`), plus `whoami` / `id`.
- Add `/os/config/login.toml` with `requireLogin` and `defaultUser` auto-login support.
- Initialize `USER`, `HOME`, `SHELL`, and `cwd` on session start.

### Phase 2: Password Auth & Interactive Login
- Implement password hashing, per-user random salt, and constant-time comparison.
- Build `login` (echo disabled during password entry), `logout`, `become`, and the `user` command (`user add`, `user edit`, `user remove`, `user password`, `user list`).
- Add failed-attempt exponential backoff/lockout and audit logging (no secrets logged).

### Phase 3: OS-Level Permissions & Isolation
- Persist and enforce `userId`, `groupId`, and `mode` bits across filesystem operations.
- Enforce process signaling (`kill`), inspection, and IPC ownership checks.
- Isolate TTY/console scrollback and buffers across login/logout transitions.
- Add optional idle lock/logout timer.

### Phase 4: GUI/Remote Login & Optional ThinServer Integration
- Add GUI/framebuffer login screen with masked password input.
- If using ThinServer for multiuser sessions, add per-user auth/sandboxing/session ownership (Section 6) and wire challenge-response login.

### Phase 5: Hardening & UX Polish
- Add `admin <cmd>` with allowlisted commands and audit logging.
- Add optional Ed25519 key or token auth for headless/automated sessions.
- Run security and soak tests covering auth bypass, lockout, replay, and cross-user isolation.

---

## 8. Verification & Test Matrix

| Area | Key Test |
| :--- | :--- |
| Default Login | Booting with `defaultUser = "alice"` and `requireLogin = false` starts shell as `alice` with `HOME=/home/alice` and no prompt |
| Strict Mode | Booting with `requireLogin = true` and no `defaultUser` blocks shell/FS access until valid login |
| Bad Credentials | Unknown user and wrong password return identical generic error; repeated failures trigger backoff/lockout |
| Secret Hygiene | Password echo is suppressed on console/GUI; logs and debug outputs contain no plaintext passwords, salts, or hashes |
| Replay Protection | Reusing a network login challenge nonce fails |
| File Isolation | User `alice` cannot read/write/delete `bob`'s `0700` home directory or `/os/config/accounts` and `/os/config/groups`; `admin` can |
| Process Isolation | User `alice` cannot `kill` or inspect a process owned by `bob` |
| Logout Reset | After `logout`, prior user's console scrollback, open file handles, and env vars are cleared |
| Session Takeover | User `bob` cannot hijack `alice`'s active session or terminal |
| Backwards Compat | With `requireLogin = false`, existing single-user workflows continue without changes |

---

## 9. Open Questions & Decisions

1. **Authoritative user DB:** Local ParticleMan OS filesystem only, host/ThinServer config, or hybrid (host-delegated when connected, local fallback)?
2. **Default user privilege:** Keep `defaultUser` as a non-`admin` account (e.g., `userId = 1000`) with `become`/`admin` for admin tasks, or allow `userId = 0` temporarily during migration?
3. **KDF choice:** Confirm whether target 32-bit hardware has enough RAM for `Argon2id`/`scrypt` or should start with `PBKDF2-HMAC-SHA256`.
4. **Logout behavior in auto-login mode:** Drop to a `login:` prompt (recommended) or immediately re-login `defaultUser` (`respawnAutoLoginOnLogout = true`)?
5. **Group-based hardware access:** Which device classes need dedicated groups (`video`, `audio`, `net`, `storage`, `admin`)?
6. **64-bit transition:** Ensure on-disk serialization and IPC structs use fixed-width integers (`uint32` / `uint64`) so account/group records remain compatible across 32-bit and 64-bit builds.
