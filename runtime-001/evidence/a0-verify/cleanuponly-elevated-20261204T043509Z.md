# A0 CleanupOnly - elevated run (reported by the owner, verified by Main)

## Reported console output (elevated PowerShell 5.1)
A0_CLEANUP_ONLY=1 account_before=False profiles_before=3 elevated=True
A0_CLEANUP_ONLY_DONE=1 account_after=False profiles_after=0 removed=3 failed=0
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9 [rd]
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9.000 [rd]
  removed: C:\Users\dsh-probe.DESKTOP-V42JQB9.001 [rd]
A0_CLEANUP_ONLY_RESULT=CLEANED
A0_CLEANUP_ONLY_FS_WRITES=none

## Independent verification by Main (this file)
account_dsh_probe        = False
dsh_accounts             = 0
dsh_probe_profile_dirs   = 0
C:\Users\dsh-probe       = False
DSH_groups               = 0
DSH-DATA                 = False
deny F:\DSH              = 0
deny F:\                 = 0
deny F:\DeepSeek Harness = 0

## Notes
- All three folders were removed by plain 'rd /s /q' ([rd]), i.e. no ACL
  operation was needed in the elevated case. This validates the F2 ordering:
  try rd first, fall back to takeown+icacls only if rd fails.
- Verified at 20261204T043509Z (UTC).