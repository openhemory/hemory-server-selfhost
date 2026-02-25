## Why

Some users don't want automatic uploads consuming cellular data. They prefer uploads to happen only when connected to Wi-Fi (including Bluetooth-proxied iPhone Wi-Fi), while still allowing manual override when needed.

## What Changes

- Add a "Wi-Fi Only" toggle in Watch App settings (default: off), persisted via `@AppStorage("wifiOnlyUpload")`
- VaultUploader's `NWPathMonitor` network check adds cost-aware detection via `path.isExpensive`: when Wi-Fi Only is enabled, auto-upload pauses on expensive networks (cellular, personal hotspot)
- This correctly handles all watchOS network paths: Watch direct Wi-Fi, Bluetooth-proxied iPhone Wi-Fi, Bluetooth-proxied iPhone cellular, Watch direct cellular
- Manual "Upload" button in MemoriesListView shows a confirmation alert when on an expensive network and Wi-Fi Only is enabled; user can choose to continue uploading for that session
- A temporary `allowCellularOnce` flag in VaultUploader permits a single manual upload session over cellular without changing the persisted setting

## Capabilities

### New Capabilities

_(none)_

### Modified Capabilities

- `local/watchapp/inf_vault-audio-upload`: Network monitoring adds `path.isExpensive` check to detect cellular/hotspot connections; `processQueue()` skips auto-upload on expensive networks when `wifiOnlyUpload` is true; manual upload sets a one-time cellular override flag

## Impact

- `VaultUploader.swift` — network cost detection via `path.isExpensive`, conditional queue gating, one-time cellular override
- `AuraSettingsView.swift` — new "Wi-Fi Only" toggle row
- `MemoriesListView.swift` — cellular confirmation alert on manual Upload button
