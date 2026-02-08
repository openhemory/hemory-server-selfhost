# ViewModel Audit - Local-First Compliance

## Audit Checklist

All ViewModels MUST follow these Local-First principles:

- [ ] **Read from local storage first** - Never wait for network
- [ ] **No loading spinners for local data** - UI responds <100ms
- [ ] **Network operations are async/background** - Don't block UI
- [ ] **Offline-first state management** - Assume network unavailable
- [ ] **Sync status is informational only** - Never blocks user actions

## Existing ViewModels

### RecordingCardSettingsViewModel
- **Status**: ✅ Compliant
- **Reason**: Bluetooth operations are local device operations, no network dependency
- **Notes**: No changes needed

## Required ViewModels (To Be Implemented)

### ConversationListViewModel
- **Purpose**: Display list of recording sessions
- **Local-First Requirements**:
  - Load from local FileSystem/MetadataService immediately
  - Display sync status as badge (non-blocking)
  - Background sync to iCloud
  - Search uses local index only

### ConversationDetailViewModel
- **Purpose**: Display single session details
- **Local-First Requirements**:
  - Load meta.json from local storage
  - Display transcript from local SRT file
  - Audio playback from local files
  - Edits save locally first, sync in background

### VoiceprintListViewModel
- **Purpose**: Manage voiceprint profiles
- **Local-First Requirements**:
  - Load from local voiceprints directory
  - Create/edit saves locally first
  - Sync to Vault in background

## Implementation Pattern

```swift
@MainActor
class ConversationListViewModel: ObservableObject {
    @Published var conversations: [SessionMetadata] = []
    @Published var isLoading = false // Only for initial load
    @Published var syncStatus: [String: SyncStatus] = [:]
    
    private let metadataService = MetadataService.shared
    private let iCloudService = iCloudSyncService.shared
    
    func loadConversations(for date: Date) async {
        // 1. Load from local storage IMMEDIATELY
        conversations = await metadataService.listMetadata(for: date)
        
        // 2. Background: Check iCloud sync status (non-blocking)
        Task.detached(priority: .background) {
            await self.updateSyncStatus()
        }
    }
    
    private func updateSyncStatus() async {
        for conversation in conversations {
            let url = await FileSystemService.shared.sessionDirectoryURL(
                sessionId: conversation.sessionId,
                createdAt: conversation.createdAt
            )
            let status = await iCloudService.getSyncStatus(for: url)
            await MainActor.run {
                syncStatus[conversation.sessionId] = status
            }
        }
    }
}
```

## Anti-Patterns to Avoid

❌ **Bad: Network-first loading**
```swift
func loadConversations() async {
    isLoading = true // Spinner shown
    conversations = try? await networkService.fetchConversations() // Waits for network
    isLoading = false
}
```

✅ **Good: Local-first loading**
```swift
func loadConversations() async {
    // Immediate local load - no spinner
    conversations = await metadataService.listMetadata(for: Date())
    
    // Background sync (optional)
    Task.detached { await self.syncWithCloud() }
}
```

❌ **Bad: Blocking on sync**
```swift
func saveConversation() async {
    await metadataService.saveMetadata(metadata)
    await iCloudService.uploadToCloud(metadata) // Blocks UI
    showSuccess()
}
```

✅ **Good: Save local, sync background**
```swift
func saveConversation() async {
    await metadataService.saveMetadata(metadata)
    showSuccess() // Immediate feedback
    
    Task.detached { await iCloudService.uploadToCloud(metadata) }
}
```

## Audit Results

| ViewModel | Compliant | Issues | Action Required |
|-----------|-----------|--------|-----------------|
| RecordingCardSettingsViewModel | ✅ | None | None |
| ConversationListViewModel | ⚠️ | Not implemented | Create with Local-First pattern |
| ConversationDetailViewModel | ⚠️ | Not implemented | Create with Local-First pattern |
| VoiceprintListViewModel | ⚠️ | Not implemented | Create with Local-First pattern |

## Next Steps

1. Implement ConversationListViewModel following the pattern above
2. Implement ConversationDetailViewModel
3. Implement VoiceprintListViewModel
4. Add unit tests verifying <100ms response time
5. Test offline scenarios for all ViewModels
