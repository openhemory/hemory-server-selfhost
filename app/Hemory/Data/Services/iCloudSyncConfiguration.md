# iCloud Sync Configuration

## Decision: iCloud Documents (CloudDocuments)

**Chosen approach**: iCloud Documents  
**Container**: `iCloud.app.hemory`  
**Rationale**: 
- User data is visible in Files app (transparency)
- Users can manually manage/export data
- Aligns with Local-First principle of data ownership
- System-level sync, zero configuration for users

## Entitlements Configuration

Already configured in `Hemory.entitlements`:

```xml
<key>com.apple.developer.icloud-services</key>
<array>
    <string>CloudKit</string>
    <string>CloudDocuments</string>
</array>

<key>com.apple.developer.ubiquity-container-identifiers</key>
<array>
    <string>iCloud.app.hemory</string>
</array>
```

## Directory Structure in iCloud

The `Hemory/` directory in Documents will be synced to iCloud Drive:

```
iCloud Drive/
└── Hemory/
    └── conversations/
        └── 2026/
            └── 02/
                └── 08/
                    └── session_20260208_143022_abc123/
                        ├── audio/
                        ├── transcript/
                        └── meta.json
```

Users can access this via:
- Files app → iCloud Drive → Hemory
- Finder (macOS) → iCloud Drive → Hemory

## Implementation Notes

1. **NSFileCoordinator**: Required for safe concurrent access during iCloud sync
2. **NSMetadataQuery**: Monitor sync status (uploading/downloading/current)
3. **Ubiquity Container**: Use `FileManager.url(forUbiquityContainerIdentifier:)` to get iCloud root
4. **Fallback**: If iCloud unavailable, use local Documents directory only

## Testing

- Test with iCloud signed in/out
- Test with multiple devices (iPhone, iPad)
- Test offline → online sync
- Verify Files app visibility
