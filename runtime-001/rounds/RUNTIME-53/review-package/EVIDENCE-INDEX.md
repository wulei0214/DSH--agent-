# RUNTIME-53 evidence index

RUNSTAMP (authoritative run) = 20261205T075325Z

## Authoritative evidence (use these)
evidence/20261205T075325Z/
  00_baseline/git-baseline.txt            git status / log -3 / HEAD / origin / stash at start
  00_baseline/test_demo-git-probe.txt     proof that F:\DSH\test_demo is NOT a git repo
  01_orchestration/events.jsonl           authoritative event stream, 37 events, replayable
  02_task-01_final-normal/                TASK-01 normal 2-agent loop (accepted + integrated)
  02_task-02_final-inject/                TASK-02 failure injection + watchdog reclaim
  05_reports/defect-workspace-write.txt   F-R53-01 controlled A/B evidence
  05_reports/probe1-wsw-raw.txt           probe 1 raw worker stream (workspace-write)
  05_reports/probe2-dfa-raw.txt           probe 2 raw worker stream (danger-full-access control)
  06_a0a1/a1-readonly-inventory.txt       A1 seven-requirement read-only inventory

## Development-path evidence (kept on purpose, not authoritative)
  01_orchestration/events.attempts-1-3.jsonl   early attempts incl. the UTC/local TIMEOUT bug
  01_orchestration/events.rev2.jsonl           revision-2 runs
  02_task-01_firstnormal-run_rev1/             F-R53-05 launcher path-truncation evidence
  02_task-01_rev2-normal/                      revision-2 normal run
  02_task-02_attempt1_natural-drain/           F-R53-02: killing only the worker root drains the job
  02_task-02_attempt2-3_stale-verdict-pollution/  F-R53-03: stale verdict reuse
  02_task-02_attempt4-main-hang/               aborted attempt (harness job timeout)
  02_task-02_attempt5-aborted/                 aborted attempt (same)
  02_task-02_rev2-inject/                      revision-2 injection run

## Earlier run stamps (superseded, kept for completeness)
evidence/20261205T064547Z/   first workspace + git baseline capture
evidence/20261205T074334Z/   launcher argument-splitting debug
evidence/20261205T075126Z/   first watchdog mis-TIMEOUT run (F-R53-04)

## Behaviour of this host that shaped the run
  - workspace-write sandbox cannot provision on this machine (Win32 5). Workers used
    danger-full-access. R53 therefore does NOT claim least-privilege execution.
  - Killing the worker root makes its own children exit within ~2-3 s, so the reclaim
    test uses launcher-created members of the SAME job instead of worker descendants.