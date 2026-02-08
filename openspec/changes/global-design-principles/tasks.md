## 1. Sync Specs to Main Repository

- [x] 1.1 Sync `specs/local-first-principles/spec.md` to `openspec/specs/arch/local-first-principles/spec.md`
- [x] 1.2 Sync delta spec `specs/arch/global/spec.md` to `openspec/specs/arch/global/spec.md` (append ADDED Requirements)
- [x] 1.3 Sync delta spec `specs/local/iosapp/inf_local-first/spec.md` to `openspec/specs/local/iosapp/inf_local-first/spec.md` (replace TODO content)

## 2. Update Documentation

- [x] 2.1 Update `openspec/specs/arch/global/spec.md` to reference `spec.local-first-principles` in the new Local-First requirement
- [x] 2.2 Update `openspec/specs/arch/vault/spec.md` Purpose section to clarify Vault's role as "服务端同步副本（Secondary Copy）"
- [x] 2.3 Add comment in Vault spec explaining the two-level "source of truth" concept (Vault internal vs global architecture)

## 3. iOS Implementation - Directory Structure

- [x] 3.1 Define session directory structure schema: `{base_path}/{session_id}/audio/`, `transcript/`, `meta.json`
- [x] 3.2 Implement `FileSystemService` to create and manage session directories
- [x] 3.3 Add human-readable timestamp to directory/file names (e.g., `session_20260208_143022/`)
- [x] 3.4 Ensure directory structure is compatible with iCloud sync (avoid special characters, deep nesting)

## 4. iOS Implementation - meta.json Schema

- [x] 4.1 Define `SessionMetadata` model with fields: session_id, created_at (ISO 8601), duration, title, tags, sync_status, device_source
- [x] 4.2 Implement JSON encoding/decoding for `SessionMetadata`
- [x] 4.3 Add `MetadataService` to read/write meta.json files
- [x] 4.4 Ensure meta.json is written atomically (write to temp file, then rename)

## 5. iOS Implementation - iCloud Sync Integration

- [x] 5.1 Configure iCloud container in Xcode project (decide: iCloud Documents vs CloudKit)
- [x] 5.2 Set up NSFileCoordinator for safe file access during iCloud sync
- [x] 5.3 Implement iCloud sync status monitoring (NSMetadataQuery)
- [x] 5.4 Add UI indicator for iCloud sync status (optional, non-blocking)
- [x] 5.5 Test offline mode: verify all features work without iCloud connection

## 6. iOS Implementation - Offline Support

- [x] 6.1 Audit all ViewModels to ensure they read from local storage first
- [x] 6.2 Implement local search index (SQLite FTS or Spotlight) for <100ms response time
- [x] 6.3 Add offline mode detection and graceful degradation for network-dependent features
- [x] 6.4 Implement sync queue for offline edits (pending operations stored locally)

## 7. iOS Implementation - Sync Conflict Resolution

- [x] 7.1 Define sync_status enum: local_only, syncing, synced, conflict
- [x] 7.2 Implement last-write-wins conflict resolution (initial version)
- [x] 7.3 Add conflict detection logic (compare timestamps and device_source)
- [x] 7.4 Store conflict metadata in meta.json for future CRDT migration

## 8. Validation and Testing

- [x] 8.1 Write unit tests for FileSystemService (directory creation, path safety)
- [x] 8.2 Write unit tests for MetadataService (JSON encoding/decoding, atomic writes)
- [x] 8.3 Write integration tests for offline scenarios (record, view, edit without network)
- [x] 8.4 Test iCloud sync across multiple devices (iPhone, iPad)
- [x] 8.5 Test UI response time: verify <100ms for common operations (view list, search, open detail)
- [x] 8.6 Test data export: verify all data can be exported in open formats

## 9. Documentation and Review

- [x] 9.1 Document session directory structure in iOS codebase (README or inline comments)
- [x] 9.2 Document meta.json schema with example
- [x] 9.3 Update architecture diagrams to show iCloud + Vault dual-channel sync
- [x] 9.4 Review all new specs for offline scenario coverage (per global requirement)
- [x] 9.5 Conduct design review with team to address Open Questions (Watch data flow, iCloud container, export format, conflict resolution)
