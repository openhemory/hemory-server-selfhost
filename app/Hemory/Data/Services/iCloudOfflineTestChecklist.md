# iCloud Offline Mode Test Checklist

## Test Environment Setup

1. **Device**: iPhone/iPad with iOS 17.0+
2. **iCloud Status**: Toggle between signed in/out
3. **Network**: Toggle Airplane Mode on/off

## Test Scenarios

### Scenario 1: iCloud Not Available (User Not Signed In)

**Steps:**
1. Sign out of iCloud in Settings
2. Launch Hemory app
3. Create a new recording session
4. Verify session directory created in local Documents
5. Verify meta.json written successfully
6. View session list
7. Play back recording

**Expected Results:**
- ✅ All features work normally
- ✅ Data stored in local Documents directory
- ✅ No sync status indicator shown (or shows "本地")
- ✅ No error messages about iCloud

### Scenario 2: Offline Mode (Airplane Mode)

**Steps:**
1. Sign in to iCloud
2. Enable Airplane Mode
3. Create a new recording session
4. Edit session metadata (title, tags)
5. View session list
6. Search for sessions

**Expected Results:**
- ✅ All features work normally
- ✅ Data written to local storage immediately
- ✅ Sync status shows "本地" or "待同步"
- ✅ UI remains responsive (<100ms)
- ✅ No loading spinners

### Scenario 3: Offline → Online Transition

**Steps:**
1. Create 3 sessions while offline (Airplane Mode on)
2. Verify all sessions visible in app
3. Disable Airplane Mode (go online)
4. Wait for iCloud sync to start
5. Monitor sync status indicators

**Expected Results:**
- ✅ Sessions automatically sync to iCloud
- ✅ Sync status changes: 本地 → 同步中 → 已同步
- ✅ No data loss during sync
- ✅ User can continue using app during sync

### Scenario 4: iCloud Available but Slow Network

**Steps:**
1. Use Network Link Conditioner (3G/Edge profile)
2. Create a new session with large audio files
3. Continue using app while upload in progress

**Expected Results:**
- ✅ UI remains responsive
- ✅ Sync happens in background
- ✅ User can create new sessions during upload
- ✅ Sync status shows "同步中" but doesn't block UI

### Scenario 5: Multi-Device Sync (Requires 2 Devices)

**Steps:**
1. Device A: Create session while online
2. Wait for sync to complete
3. Device B: Open app, verify session appears
4. Device B: Edit session metadata
5. Device A: Verify changes appear

**Expected Results:**
- ✅ Sessions sync across devices
- ✅ Metadata changes propagate
- ✅ No conflicts (last-write-wins)

### Scenario 6: Files App Visibility

**Steps:**
1. Create a session in Hemory app
2. Open Files app
3. Navigate to iCloud Drive → Hemory

**Expected Results:**
- ✅ Hemory folder visible in iCloud Drive
- ✅ Session directories visible with human-readable names
- ✅ Can open meta.json in text editor
- ✅ Can play audio files directly from Files app

## Performance Verification

### Response Time Test

**Requirement**: UI operations MUST respond within 100ms

**Test:**
1. Open session list (measure time to first render)
2. Tap on session (measure time to detail view)
3. Search for keyword (measure time to results)
4. Switch between tabs (measure time to render)

**Tools:**
- Xcode Instruments (Time Profiler)
- Manual stopwatch for perceived latency

**Expected:**
- ✅ All operations < 100ms
- ✅ No network calls blocking UI thread

## Failure Scenarios

### Test: iCloud Quota Exceeded

**Steps:**
1. Fill iCloud storage to near capacity
2. Create large recording session
3. Observe behavior

**Expected:**
- ✅ Local storage continues to work
- ✅ User notified of iCloud storage issue
- ✅ Data remains accessible locally

### Test: iCloud Sync Conflict

**Steps:**
1. Device A: Edit session offline
2. Device B: Edit same session offline
3. Both devices go online

**Expected:**
- ✅ Conflict detected
- ✅ Sync status shows "冲突"
- ✅ Last-write-wins applied (or user prompted)

## Test Results Template

```
Date: ____________________
Tester: __________________
Device: __________________
iOS Version: _____________

Scenario 1: [ ] Pass [ ] Fail
Scenario 2: [ ] Pass [ ] Fail
Scenario 3: [ ] Pass [ ] Fail
Scenario 4: [ ] Pass [ ] Fail
Scenario 5: [ ] Pass [ ] Fail
Scenario 6: [ ] Pass [ ] Fail

Performance: [ ] Pass [ ] Fail
Failures: [ ] Pass [ ] Fail

Notes:
_________________________________
_________________________________
```
