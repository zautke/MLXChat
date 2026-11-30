# INSTRUCTIONAL INSIGHTS — feat/mlx-ipad-implementation

## Patterns that worked

- **Pre-seed SPM's artifact cache to bypass the keychain wedge**: compute the cache key by mangling the artifact URL (keep `[A-Za-z0-9_.]`, else `_`), download with curl, verify sha256 against the manifest, drop it in `~/Library/Caches/org.swift.swiftpm/artifacts/<key>`. SPM then never hits the network/keychain for it.
- **Xcode MCP headless flow**: `sudo xcrun mcp-server allow-folder /path --always` (or `/` for whole disk) → `xcrun mcp-server open <project>` → call `tools.xcode.BuildProject({workspaceIdentifier})`. 29 s builds, 0 errors. `xcrun mcp-server status` to verify; the opencode `xcode` MCP entry needs the same allow-list.
- **ASC API for everything except the one portal-only toggle**: create App IDs, list certs/devices, create/download profiles — all scriptable with a 15-line python + pyjwt. Only capability enablement for Increased Memory Limit is portal-only.
- **Verify signing, never trust it**: after every signing-related change: `codesign -d --entitlements :-` + decode `embedded.mobileprovision` + inspect the `.xcent`. Three different layers can each silently drop your entitlements.
- **Crash forensics on iOS 27**: `devicectl` can copy `.ips` crash logs off the device; modern .ips files are self-symbolicated enough to read the faulting frame directly (`swift_task_isCurrentExecutorWithFlagsImpl` → actor-isolation trap).
- **Parallel research agents + one synthesis pass** beat one big research task; give each agent a narrow question set and demand dated, sourced answers.
- **Audit agents should write to `docs/audits/`** and not touch source; fixes land as a separate reviewed step.

## Anti-patterns observed (this repo, this month)

- Trusting `-allowProvisioningUpdates` to "just work" — it silently produced wildcard-signed builds with stripped entitlements.
- Assuming `xcodebuild` failure output means what it says when the real issue was a stale `.xcent` — `clean build` after signing changes.
- Swift 6 `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor` + CoreAudio callbacks = guaranteed trap; annotate audio-thread closures `nonisolated` from day one.
- `URLSession.default` (60 s request timeout) for multi-GB downloads — will eventually kill any large-file transfer.
- Editing files under a subagent's feet — coordinate scopes or sequence audits before fixes.

## Handoff contract checklist (for the next agent)

1. Read `CURRENT_TASK_STATE.md` → `PLANS.md` → `REMEMBER.md` (in that order).
2. Check `git status` and `git log --oneline -3` — expect `ec51c5c` or later on `feat/mlx-ipad-implementation`.
3. If fixing the mic crash: touch only `MLXChat/Voice/*` + `ComposerView.swift`; rebuild with `xcodebuild clean build ... -destination 'platform=iOS,id=00008132-001C383636B9001C'`; install with `xcrun devicectl device install app`; verify with screenshot.
4. Do not re-download models on largo.
