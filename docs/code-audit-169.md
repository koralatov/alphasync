# AlphaSync 2.0.5 build 169 code audit

The audit started from master at `c0397e2e29fd472e9bc2b42bf926103a626c9af5`.  It covered the active Swift targets, USB and file-operation lifetimes, codecs, file publication, the browser and settings, Help, and the build, verification, and publication scripts.  The frozen 1.5.1 file driver was the reference for the Neo’s write transaction and legacy duplicate-name preflight.

| Finding | Change |
| --- | --- |
| A URL’s decoded path could be opened as a local file, and a short import read could end an import early. | Require local file URLs at the drop and file-reader boundaries.  Read to EOF under the existing size cap. |
| The newer create path omitted the legacy duplicate-name check.  Acknowledging the write did not verify the new name. | Check live applet names case-insensitively before creating or renaming.  Verify a new file’s name and contents.  The attribute and file write commands retain their existing formats. |
| File indices can remain the same after a file changes. | Recheck the selected file’s details across dialogs, reads, backup, export, and writing.  Keep the original-text and recovery gates. |
| A zero character code produced an unreadable dictionary word.  Conversion could collect more unique words than the format could store. | Reject the offending symbol for dictionary imports and enforce the capacity while collecting distinct words.  Stream AlphaWord scalars without copying the input to an array. |
| A Stop arriving after backup work finished could report a stopped backup alongside a completed folder. | Record the interruption where copying stops.  Use one file plan and date throughout the backup. |
| A rejected attribute commit lost the Neo’s diagnostic detail, and a failure could refer to a recovery copy that had never been made. | Show the reply detail when supplied.  Name a recovery copy only when one exists.  Iain’s reported `0x1E / 0x90` remains a physical reproduction case. |
| Older discovery errors could appear during a new refresh.  Settings could disagree with the system’s login-item registration. | Ignore stale discovery failures and report matching errors.  Reconcile the toggle with the system state without changing registration. |
| Add confirmation, compact keyboard guidance, and several archive safeguards needed verification. | Exercise both Add dialogs with native key events in both appearances, capture the keyboard warning, reject ambiguous archives before extraction, and guard local public-release preparation against private settings. |

Apple documents the distinction between a registered helper, eligibility to run, and approval in System Settings.  [Service Management status](https://developer.apple.com/documentation/servicemanagement/smappservice/status-swift.enum).

The private full-build milestone targets 234 Swift regressions and 58 packaging and Help fixtures per pinned host.  Keep the combined 120-second native interface deadline, the existing layout and Find assertions, and twelve confirmation observations per host.  Independently verify all four artifacts and twelve asset hashes and review the 148 native captures.  Run both exact packaged editions on Apple Silicon and check signatures, architectures, matching symbols, and both Help books.  Publication is outside the requested build.

The [manual checklist](../tests/manual-checks.md#build-169-audit-checks) covers physical testing.  The hosted checks stay separate from physical Neo transfers, final compositor rendering, VoiceOver, macOS 13 runtime, native Help Viewer, and Login Items approval.

## Verified build

Exact source `50e976056bb152c57a3bd9b2cbd419d2a8541883` passed [run 45771884280](https://github.com/koralatov/alphasync/actions/runs/45771884280) on both pinned hosts.  Each passed 234 Swift regressions, 58 fixtures, the bounded native interface checks, and both app and helper builds.  Both exact canonical downloads ran on Apple Silicon.  Four artifact digests, all twelve asset hashes, both Help books, and 148 captured images passed independent checks.  The private Apple Silicon ZIP is saved separately.  The [verification record](../releases/verification/2.0.5-169/verification.json) includes the result, capture limits, and protection checks.
