# Design Review - Global Local-First Principles

## Review Date: TBD
## Attendees: TBD

## Purpose

Review the Local-First design principles implementation and address open questions before finalizing the change.

## Agenda

### 1. Overview (5 min)
- Local-First principles: 9 core requirements
- Implementation scope: iOS directory structure, iCloud sync, offline support, conflict resolution
- Progress: 34/38 tasks complete (specs, code, tests done; review pending)

### 2. Architecture Review (15 min)

**Key Decisions Made:**
1. ✅ iCloud Documents (not CloudKit) for user-visible sync
2. ✅ Vault repositioned as "Secondary Copy" (not primary data source)
3. ✅ Last-Write-Wins conflict resolution (CRDT deferred)
4. ✅ SQLite FTS5 for local search (<100ms target)
5. ✅ Dual-channel sync: iCloud + Vault (independent)

**Review Points:**
- Does the dual-channel approach meet product requirements?
- Is the Vault role clarification clear to all teams?
- Are the offline guarantees sufficient?

### 3. Open Questions (30 min)

#### Q1: Watch Data Flow Adjustment

**Current**: Watch → Azure (direct upload)  
**Proposed**: Watch → iPhone → (iCloud + Vault)

**Discussion Points:**
- Battery impact of Watch → iPhone transfer
- Network efficiency (cellular vs WiFi)
- User experience during transfer
- Implementation complexity

**Decision Needed**: Keep current flow or migrate to Local-First pattern?

#### Q2: iCloud Container Choice

**Current**: iCloud Documents (already configured)  
**Alternative**: CloudKit (more control, less transparency)

**Discussion Points:**
- User visibility in Files app (Documents) vs hidden (CloudKit)
- Sync reliability and performance
- Storage quota management
- Data portability

**Decision Needed**: Confirm iCloud Documents or switch to CloudKit?

#### Q3: Data Export Format

**Options:**
1. ZIP archive with directory structure preserved
2. Flat directory with all files
3. Structured export (JSON manifest + files)

**Discussion Points:**
- User-friendliness for non-technical users
- Import compatibility with other tools
- Incremental export support
- File size considerations

**Decision Needed**: Which export format to implement?

#### Q4: Conflict Resolution Strategy

**Current**: Last-Write-Wins (implemented)  
**Future**: CRDT (marked as TODO)

**Discussion Points:**
- Is Last-Write-Wins acceptable for MVP?
- When should CRDT be prioritized?
- User notification for conflicts?
- Conflict history preservation

**Decision Needed**: Confirm Last-Write-Wins for initial release?

### 4. Implementation Review (15 min)

**Completed:**
- ✅ Specs synced to main repository
- ✅ iOS services implemented (FileSystem, Metadata, iCloud, Search, Sync, Conflict)
- ✅ Unit tests written
- ✅ Architecture documentation updated

**Pending:**
- ⚠️ Xcode test target setup (HemoryTests not in project yet)
- ⚠️ Physical device testing (iCloud sync, multi-device)
- ⚠️ Performance validation (<100ms response time)
- ⚠️ Design review (this meeting)

**Review Points:**
- Code quality and architecture alignment
- Test coverage adequacy
- Documentation completeness

### 5. Risks & Mitigations (10 min)

| Risk | Impact | Mitigation |
|------|--------|------------|
| iCloud sync unreliability | High | Local-first ensures data safety; iCloud is enhancement |
| 100ms response target unmet | Medium | Local SQLite index + lazy loading |
| Conflict resolution data loss | High | Conflict metadata preserved for future CRDT |
| Watch data flow change complexity | Medium | Defer to separate change if needed |

### 6. Next Steps (5 min)

**Immediate:**
1. Resolve open questions (Q1-Q4)
2. Add HemoryTests target to Xcode project
3. Run tests on physical devices
4. Validate performance targets

**Follow-up Changes:**
1. Watch data flow adjustment (if decided)
2. Data export implementation
3. CRDT conflict resolution (future)
4. End-to-end encryption (future)

## Decision Log

### Decision 1: Watch Data Flow
- **Status**: [ ] Keep current [ ] Migrate to Local-First [ ] Defer
- **Rationale**: _______________
- **Owner**: _______________
- **Timeline**: _______________

### Decision 2: iCloud Container
- **Status**: [ ] Confirm Documents [ ] Switch to CloudKit
- **Rationale**: _______________
- **Owner**: _______________

### Decision 3: Export Format
- **Status**: [ ] ZIP [ ] Flat [ ] Structured [ ] Other: _______
- **Rationale**: _______________
- **Owner**: _______________

### Decision 4: Conflict Resolution
- **Status**: [ ] Confirm Last-Write-Wins [ ] Prioritize CRDT
- **Rationale**: _______________
- **Owner**: _______________
- **Timeline**: _______________

## Action Items

| Action | Owner | Due Date | Status |
|--------|-------|----------|--------|
| Resolve Q1-Q4 | Team | TBD | Pending |
| Add test target to Xcode | iOS Dev | TBD | Pending |
| Device testing | QA | TBD | Pending |
| Performance validation | iOS Dev | TBD | Pending |
| Archive change | Lead | TBD | Pending |

## Notes

_Add meeting notes here_
