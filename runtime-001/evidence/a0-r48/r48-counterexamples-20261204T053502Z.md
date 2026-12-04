# RUNTIME-48 counter-example results

Generated: 20261204T053502Z (UTC)

Cases: 28  Passed: 28  AllPassed: True

| case | target | expected verdict | actual verdict | expected exit | actual exit | result | note |
|---|---|---|---|---|---|---|---|
| R48-01 | T-JOB-02 | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | required boolean field missing |
| R48-02 | T-JOB-02 | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | required boolean field is $null |
| R48-03 | T-JOB-02 | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | required boolean field is the string "true" |
| R48-04 | T-JOB-02 | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | required boolean field is the integer 1 |
| R48-05 | T-JOB-02 | FAIL | FAIL | 0 | 0 | PASS | required boolean field is explicitly false |
| R48-06 | A0-CLEANUP | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | CLEANUP collection field missing |
| R48-07 | A0-CLEANUP | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | CLEANUP collection field is $null (not an empty array) |
| R48-08 | A0-CLEANUP | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | CLEANUP collection field is a string |
| R48-09 | A0-CLEANUP | PASS | PASS | 0 | 0 | PASS | CLEANUP collection field is a valid empty array |
| R48-10 | A0-CLEANUP | FAIL | FAIL | 0 | 0 | PASS | CLEANUP collection field is a non-empty array |
| R48-11 | A0-CLEANUP | DEFERRED | DEFERRED | 0 | 0 | PASS | deferred non-empty: postponed, not completed |
| R48-12 | A0-CLEANUP | FAIL | FAIL | 0 | 0 | PASS | remainingDirs non-empty |
| R48-13 | T-JOB-02 | FAIL | FAIL | 0 | 0 | PASS | PIDs remain in the job after TerminateJobObject |
| R48-14 | T-JOB-02 | FAIL | FAIL | 0 | 0 | PASS | PID list empty before terminate: no tree exercised |
| R48-15 | ASSERTIONS | FAIL | FAIL | 1 | 1 | PASS | single assertion failure |
| R48-16 | ASSERTIONS | FAIL | FAIL | 1 | 1 | PASS | multiple assertion failures |
| R48-17 | T-JOB-02 | PASS | PASS | 0 | 0 | PASS | normal data passes |
| R48-18 | ASSERTIONS | PASS | PASS | 0 | 0 | PASS | all assertions true |
| R48-19 | T-JOB-02 | NOT_VERIFIED | NOT_VERIFIED | 0 | 0 | PASS | condition could not be observed (never resumed) |
| R48-20 | A0-CLEANUP | PASS | PASS | 0 | 0 | PASS | cleanup fully clean |
| R48-21 | T-CROSS-01 | NOT_VERIFIED | NOT_VERIFIED | 0 | 0 | PASS | WAIT_TIMEOUT / 259 is STILL_ACTIVE |
| R48-22 | T-STDIO-01 | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | owner=null is invalid evidence, marker alone cannot pass |
| R48-23 | T-STDIO-01 | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | markerSeen is the string "true", not a boolean |
| R48-24 | T-STDIO-02 | PASS | PASS | 0 | 0 | PASS | all stdio conditions satisfied with correct types |
| R48-25 | ASSERTIONS | FAIL | FAIL | 1 | 1 | PASS | empty assertion set proves nothing |
| R48-26 | A0-CLEANUP | PASS | PASS | 0 | 0 | PASS | removed may be empty but must be a real collection |
| R48-27 | A0-CLEANUP | FAIL | FAIL | 0 | 0 | PASS | profile folder still in the dsh-probe* namespace |
| R48-28 | A0-CLEANUP | INSUFFICIENT_EVIDENCE | INSUFFICIENT_EVIDENCE | 0 | 0 | PASS | accountDeleted as string is not boolean evidence |
