<p align="center"><img src="assets/cpv.png" width="112" alt="CPV"></p>
<h1 align="center">Custom Planets & Variants</h1>
<p align="center">自定义星球和变种 · Rust / Flutter</p>
<p align="center"><a href="README.md">简体中文</a> · <b>English</b></p>

A standalone planet and variant configuration tool for Helldivers 2. Search planets, combine effects, configure operations and regions, and keep reusable plans in one place.

[Download for Windows x64](https://github.com/cainiao524/custom-planets-variants/releases/latest) · [Release history](https://github.com/cainiao524/custom-planets-variants/releases)

[Official data maintenance guide (Chinese)](docs/UPDATE_OFFICIAL_GRANTS.md) · [Public grant archive](https://github.com/cainiao524/custom-planets-variants/blob/official-grants/official-grants.json)

## 2.5.5

### Automaton surge groups

- In **Variant groups → Automatons**, Heavy Armor Surge (#1354 + #1355), Hulk Surge (#1356 + #1357) and Devastator Surge (#1358 + #1359) each link a spawn modifier to a map marker. Each group takes two slots. Older linked markers gain the modifier if space allows and the modifier has not been excluded.
- Use **Quick filters → All faction surges** to choose either member independently. Selecting both links them. Removing one leaves the other selected. Enemy counts also depend on mission, difficulty and spawn caps.

### Ship decor

Under Galaxy rules → Ship decor, follow the game, select Liberty Day or Festival of Reckoning, show both, or hide both. Save the rules and wait for a war update. Reload the bridge if the props have not changed.

CPV matches `globalEvents[].id32` and reuses existing events. If the requested selection cannot fit in the first eight slots, the original decor is kept. The connection page shows the result of the last status update.

Select Follow game and save before switching back to an older build. Both themes were visible together in a Steam client test. The client needs the corresponding scene assets. Guest visibility is unverified.

![Ship decor](ui/test/previews/16-ship-decor.png)

## 2.5.4

Updated stratagem registrations and the Buzzard rearm mapping. New planets can use hidden terrain directly. Existing planets support terrain risk estimates, biome sync and guest codes.

### Online effect text

Use Overview → Official sync & history → Refresh text to fetch Chinese and English names and descriptions separately. Automatic checks follow the official sync interval. Manual-only mode disables automatic requests.

CPV reads the [main branch catalog](https://github.com/cainiao524/custom-planets-variants/blob/main/assets/war_catalog.json) anonymously. It accepts text only for matching official definitions and keeps the last validated cache on network errors. Type 32 uses its own archive. After a one-time client upgrade, further text changes require no new release.

### Co-op terrain and biome sync

Select a planet and a terrain source. The picker estimates risk from layout, cities, factories, conflicting terrain selections, special worlds and environmental modifiers. Low risk still needs multiplayer testing. Base templates require confirmation.

1. The host applies terrain and copies the guest code. Biome sync applies to all existing-planet overrides. New plans enable it by default. Legacy plans retain original biomes.
2. Guests paste an `HSL-T1-` code and review it before replacing the saved terrain set. Up to 64 existing planets can be shared. Effects and equipment are preserved. Check legacy map edits separately.
3. Restart the game on all machines with the proxy running. Use the plan library for custom planets. Their biome option is in Map edits.

The local layout table was checked against [Strain Lab v1.8.1 terrain data](https://github.com/BitterG/hd2-strain-lab/blob/v1.8.1/assets/terrain_catalog.json), which also provides biome and compatibility metadata. All 273 active biome IDs matched WarInfo. Codes use the [HSL-T1 format](https://github.com/BitterG/hd2-strain-lab/blob/v1.8.1/internal/config/plan.go). The checksum checks for errors and cannot authenticate a sender.

### Buzzard rearm

The December 31, 2026 item catalog links rearm #155 to ItemID `2218957487`, MixID `4294006725` and permit `1971768661`. Strikes keep native rearm handling. Effect #1441 adjusts cooldown by an inferred -90 seconds and grants no extra slot.

### Cities, factories and other regions

Use Cities and factories in Planet settings to search by name, ID or official deployment. The picker excludes templates already placed on this planet. Restart the game after saving new definitions.

- The bundled [WarInfo](https://api.live.prod.thehelldiversgame.com/api/WarSeason/801/WarInfo) reference uses war 801, layout 735. It includes 198 deployed cities, 13 deployed factories and one unclassified region. The other 146 cities and 10 factories have suggested, editable values. MASKIN (#3216000044) uses size 0, 1000000 HP, flags 0 and a damage multiplier of 1.5.
- Official deployment tracks the latest official region definitions. Current mission availability also depends on Status and campaign conditions. Custom placements do not change official badges.
- Official sync updates recognized templates. Search Other regions for new hashes or new types. Unknown types remain unclassified until identified. Definitions with incompatible fields stay read-only. New hashes must also be present in the running game's WarInfo.
- Template metadata comes from [helldivers-2/json](https://github.com/helldivers-2/json/blob/master/planets/planetRegion.json). Maintainers can refresh packaged data with `tools/sync_region_templates.py --metadata planetRegion.json --war-info WarInfo.json` and optionally `--server ../hf-war-server`.

### Story campaigns and global resources

1. Under **Galaxy rules → Status & events**, choose the story campaign progress title. The game default, generic high-priority title, TCS construction and Gloom research are available. All type 2 campaigns share this title. It leaves mission pools and progress values unchanged.
2. Expand **Global resource meters** to change Dark Energy, Illuminate Fleet Strength or Cyberstan reserves. Apply the draft, then save galaxy settings. Use original restores just that meter.
3. Choose **Story campaign** in Planet settings to use the title. Any non-defense campaign can link an event. The two presets are intended for the Illuminate. Dark Energy uses event 2 with a default potential build-up of 12. Fleet Strength uses event 3. Reserves have no verified planet link.
4. Select **Keep original event** to remove a link. A missing meter skips the link. Native defenses and unrelated events take priority. Matching events retain their timing and health. Newly created events renew every 48 hours while configured.

The link changes status data only. It does not simulate campaign outcomes. The fleet takes precedence over Dark Energy in their shared display. In-game visibility depends on the client and war state.

## 2.5.2

- **Temporary stratagems and Rewards** label each entry as Official effect, CPV custom, CPV archive or CPV trial. Search for `Official` or `CPV` to filter by source. Archived copies also show the original official IDs.
- Choose between IDs for the same stratagem, such as the official Buzzard Mini-Nuke Strike `#1439`, custom `#9003` and archived `#1501858`. Selecting another ID with the same MixID replaces the prior pick in that scope. The combined preview counts each MixID once and shows its effective source.

## 2.5.1

- Open **Effect directory → Parameters and evidence** for raw values, value types and available resource, item and license identifiers. All 322 definitions were reviewed. Twelve effects and one grant still lack a verified identity.
- Sync now keeps reviewed descriptions and drops stale guidance when effect identities or parameters change. When only a grant's second parameter changes, CPV keeps the item name and updates the value.
- Compare `#1410` and `#1411` to see the two Investigate Void Planet mission pools. Only the latter includes Suppress Toxic Pollination in the older mission table. See `#1395` for Activate TCS+ defense conditions. Operation data comes from build 25480438 and awaits verification in the current game.

## 2.5.0

- Use **Overview → Official sync → Fetch public archive** for an anonymous, read-only download. Scheduled sync also merges archived grants. In **Rewards → Add global picks (or Add planet picks) → Archive**, search by original or local ID to select a grant after the event ends.
- The Armory registration index can generate experimental local permits for 59 entries, including Orbital Illumination Flare (ItemID 1695682779). Select entries, generate permits, add them to the draft and save the Armory plan. Permits remain local. Card visibility, deployment and multiplayer require in-game testing.

- Choose **Overview → Official sync → Sync now** to refresh public effects, planets, grants and permits. Automatic sync runs at startup and every 30 minutes. Other options are manual only, 10, 60 and 120 minutes. For a loopback game host the client uses Google Public DNS and validates HTTPS for the original hostname.
- Review up to 12 different snapshots in `official-history.json`. Select a row to inspect or export a snapshot. Failed requests keep the last valid snapshot. Saving plans and the game session catalog remain independent.
- **Offline effect lab** copies a definition for editing and exports a separate HellForge war script. Use an unused ID outside 9001–9100 and the reserved trial range. Leave the planet blank to export just the definition. Export all grants uses only Type 32 definitions from the original snapshot. Use these files in an isolated session.
- The Armory registration index accepts names, decimal IDs and hexadecimal IDs. Armory stages the permit and child together. Trial stages types for a planet. Save each draft separately. Reset clears the staged selection and filters in the dialog. Missing evidence is exported as `null`.
- The bundled snapshot is War 801 / layout 731 on 2026-12-23. Grants #1439 and #1440 link to the Buzzard mini-nuke and napalm attack. Registration, card visibility, loadout, calls and multiplayer require separate checks.

## Start in Overview

- **Rewards → Global** lists official trials and your own global picks. Muted rows remain visible. Restore all re-enables current trials locally. The source label distinguishes bundled sample data from the last recorded status.
- **Rewards → Planet** shows inherited rewards and picks for one planet. Save each scope separately. Replace all replaces native effects and skips ordinary global additions while retaining eligible global rewards. Entries with the same MixID count once. If Hot Dog remains after muting #1438, check View sources for #9034.
- **Galaxy rules** covers ordinary effects, values, events, DSS and the refresh interval. Preregistration requests 100 extra stratagems at login by default. After both catalogs load, switch registered picks between missions and wait for the next status response. Restart the game after changing preregistration, values or polling.
- **Plan library** previews JSON imports and supports merging, replacing and exporting saved planets, galaxy settings and terrain separately. Undo import checks for later edits. Reward and rule drafts last for the current session. The planet editor can also keep drafts on disk.
- **Connection & logs** shows local status. Saving writes a local file. Applied means the current plan was used to process a status response. Confirm actual grants in a mission.

![Global rewards and sources](ui/test/previews/13-rewards-global.png)

## Planets and tools

- **Map & planets** supports searches by name or ID, variant groups, map filters, cities and factories, bulk edits and plan templates.
- **Terrain** includes the build 27243501 catalog, a hidden-terrain filter, source comparisons and an offline preview. Hidden terrain and special mission combinations need in-game verification.
- **Effect library:** bilingual search, categories, multi-selection and selected-only filtering. Drag the category strip with a mouse, use the wheel or drag its horizontal scrollbar.
- **Add effects by ID:** enter an ID in a planet plan's Effects tab. Unlisted IDs can be saved and only apply when present in the current war catalog.
- **Operations:** campaign type, operation count, enemy faction, missing-region initialization and defense settings. City and special-planet campaigns need enough operation slots (default 20).
- **Rewards** supports name, effect ID and MixID searches. New temporary grants are matched against game catalogs when possible. Unresolved entries retain their IDs. Previews use extended names. Buzzard picks do not add #155. A warning appears above six rewards because availability depends on the mission and combination.
- **Weather presets:** documented Exostorm effects; experimental candidates are labeled in the interface.
- **Appearance:** custom image and video backgrounds, Wallpaper Engine video selection, Chinese / English, theme presets, colors, and frosted or solid cards.
- **Armory:** search and select primary weapons, secondary weapons and throwables, or unlock them in bulk. Saved plans write unlock rows when the game logs in again and fetches the item catalog and inventory. Missing catalog entries use a template from the same equipment category. Unnamed entries are experimental. Attachment replacements match the original attachment in existing presets. [Catalog data](https://github.com/deepseekv41flash/hd2-datamined/blob/master/docs/tables/WEAPON-CUSTOMIZATION-26251122.md) · [Unlock map](https://github.com/deepseekv41flash/hd2-network-proxy/blob/master/docs/UNLOCK-MAP-2026-11-06.md)
- **Armory & trials** saves trials separately from planet plans. Exports omit personal trials. The armory includes a hidden stratagem reference.
- **Connection management:** local certificate generation, explicitly confirmed current-user trust, Steam launch bridge and an optional upstream HTTP proxy.
- **Diagnostics:** check profile access, application integrity, certificate and proxy state, then export a local JSON report.

## Installation and use

Windows 10 / 11, 64-bit, is required.

1. Run the local **CPV_2.5.5.exe**, or extract the entire Windows ZIP and open **自定义星球和变种.exe**. The single file verifies and extracts its own runtime.
2. In Map & planets, add a planet and save its effects, operations and regions. You can go directly from Overview to Rewards to manage global trials.
3. Generate a local certificate in Connection & logs. After reviewing its purpose, select Trust certificate. Authorize the Windows UAC prompt to install automatically. Only the **current-user** trust store is used; the main application does not remain elevated.
4. Copy the generated Steam launch options into the game's Properties → General → Launch Options.
5. Fully exit the game, enable the proxy, and launch the game from Steam.

Fully restart the game after stopping the proxy. Without a valid session the bridge launches the game normally. The application does not enable the proxy or install trust by default, change system proxy settings or hosts, or install a traffic-capture driver.

### Accelerators and upstream proxies

Only required game APIs on `api.live.prod.thehelldiversgame.com` are intercepted. Login and anti-cheat connections are excluded from HTTPS decryption. Enable the upstream HTTP proxy option while the proxy is stopped if your route requires an existing proxy. This affects application processes, not Windows global proxy settings.

### Diagnostics

Open Settings → Diagnostics & logs. Enable diagnostic mode, run the checks, and export a JSON log. Reports are never uploaded automatically and exclude accounts, authentication headers, request bodies, CA private keys and screenshots.

If the window cannot open, start it from PowerShell:

```powershell
& '.\CPV_2.5.5.exe' --diagnostic
```

The default profile is `%LOCALAPPDATA%/CPV/RustProfile`; logs are under `diagnostics`. If that location is not writable, the launcher tries `.CPV/Profile` next to the executable. Set `CPV_PROFILE` to choose another profile directory.

If Windows policy rejects certificate installation, the application reports the system error. Do not change global trust policy to work around it. Removing trust only targets the certificate recorded by this application.


### About

Settings → About shows the version, license and author. **Open repository** takes you to [127MU’s original project](https://github.com/127MU/custom-planets-variants). This build reads public data anonymously. Software update checks remain disabled.

## Build from source

Install Rust stable with edition 2024 support, Flutter stable, Python 3, Visual Studio 2022 Desktop development with C++, and a Windows SDK. Development validation used Flutter 3.47.9 / Dart 3.13.7.

```powershell
.\tools\build-rust.ps1 -Test
.\tools\build-rust.ps1
cd ui
flutter pub get
flutter analyze
flutter test
cd ..
.\tools\build-flutter.ps1
```

Prepare an official-mitmproxy-based Windows Python runtime containing `python.exe`, `proxy_main.py`, dependencies and a `runtime.json` hash manifest, then package:

```powershell
python tools/package-rust.py --output dist/release --proxy-runtime C:/path/to/mitmproxy-runtime --solid-payload build/cpv-payload.xz --launcher-only
.\tools\build-rust.ps1 -Payload build/cpv-payload.xz -PayloadManifest dist/release/CPV_2.5.5/manifest.json
```

The launcher is written to `backend/target/release/cpv-launcher.exe`; copy and rename it to `自定义星球和变种.exe`. Python runtimes and generated binaries are not committed. Packaging verifies runtime hashes and required icon glyphs. If it detects missing glyphs, run `flutter clean` and rebuild.

## Layout

| Directory | Purpose |
| --- | --- |
| `backend/` | Rust host, Steam bridge and single-file launcher |
| `ui/` | Flutter interface and theme settings |
| `proxy/` | Required game API proxy addon |
| `assets/` | Icons and effect catalog |
| `tools/` | Build, packaging and validation scripts |
| `tests/` | Proxy, catalog and package regressions |

## Special thanks

- [hd2-network-proxy](https://github.com/deepseekv41flash/hd2-network-proxy) — network API and variant research.
- [hd2-datamined](https://github.com/deepseekv41flash/hd2-datamined) — game data structures and resource research.
- [hd2-srkit](https://github.com/deepseekv41flash/hd2-srkit) — related tools and technical references.
- [Morrow](https://github.com/StarrySky7D4/morrow) — interface design reference.
- [HD2 Strain Lab](https://github.com/BitterG/hd2-strain-lab) provided the reference labels for effects #1404 and #1405. CPV keeps #1406 separate. Labels do not imply in-game validation.
- [SHODAN Stat Editor](https://github.com/127MU/SHODAN-Stat-Editor) is a historical source for the standalone tool. The Windows build excludes that editor, its menus and runtime components.
- [mitmproxy](https://github.com/mitmproxy/mitmproxy), Flutter, Rust and the other open-source dependencies.

## License

**AGPL-3.0-only**. Third-party sources, revisions and licenses are documented in [`licenses/`](licenses/). This project is not affiliated with the game publisher. Catalog candidates and experimental options are not guarantees of compatibility across every game version or combination.
