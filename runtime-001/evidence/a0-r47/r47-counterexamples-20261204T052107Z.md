# RUNTIME-47 counter-example results

Generated: 20261204T052107Z (UTC)

Cases: 21  Passed: 21  AllPassed: True

| case | target | expected | actual | result | note |
|---|---|---|---|---|---|
| JOB02-01 | T-JOB-02 | FAIL | FAIL | PASS | PID list present but terminateJobOk=false |
| JOB02-02 | T-JOB-02 | FAIL | FAIL | PASS | PIDs still present in the job after TerminateJobObject |
| JOB02-03 | T-JOB-02 | FAIL | FAIL | PASS | resumeOk=true but assignOk=false |
| JOB02-04 | T-JOB-02 | FAIL | FAIL | PASS | ownerIsProbe=false |
| JOB02-05 | T-JOB-02 | NOT_VERIFIED | NOT_VERIFIED | PASS | jobPidListOk=false: PID list unreadable |
| JOB02-06 | T-JOB-02 | FAIL | FAIL | PASS | jobPidsBefore empty: no tree was exercised |
| JOB02-07 | T-JOB-02 | FAIL | FAIL | PASS | pidsStillAliveAfterKill not empty |
| JOB02-08 | T-JOB-02 | NOT_VERIFIED | NOT_VERIFIED | PASS | resumeOk=false: process never resumed |
| JOB02-09 | T-JOB-02 | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | PASS | PID list / alive fields missing |
| JOB02-10 | T-JOB-02 | PASS | PASS | PASS | all conditions satisfied |
| CLEAN-01 | A0-CLEANUP | FAIL | FAIL | PASS | failedDirs not empty |
| CLEAN-02 | A0-CLEANUP | DEFERRED | DEFERRED | PASS | deferred non-empty: postponed to reboot |
| CLEAN-03 | A0-CLEANUP | FAIL | FAIL | PASS | remainingDirs not empty |
| CLEAN-04 | A0-CLEANUP | FAIL | FAIL | PASS | accountDeleted=false |
| CLEAN-05 | A0-CLEANUP | FAIL | FAIL | PASS | profileDirsLeft=1 |
| CLEAN-06 | A0-CLEANUP | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | PASS | removed/failedDirs/deferred/remainingDirs missing |
| CLEAN-07 | A0-CLEANUP | PASS | PASS | PASS | account deleted, nothing left |
| CLEAN-08 | A0-CLEANUP | DEFERRED | DEFERRED | PASS | deferral is not completion |
| CROSS-01 | T-CROSS-01 | NOT_VERIFIED | NOT_VERIFIED | PASS | WAIT_TIMEOUT / 259 is STILL_ACTIVE |
| STDIO-01 | T-STDIO-01 | FAIL | FAIL | PASS | marker captured but owner=null |
| STDIO-02 | T-STDIO-02 | PASS | PASS | PASS | all stdio conditions satisfied |
