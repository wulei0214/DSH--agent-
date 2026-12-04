# RUNTIME-48 negative self-check transcript

Generated: 20261204T053858Z (UTC)

[NS-1-normal] target=T-JOB-02 state="normal data" expect=PASS actual=PASS exit=0 -> PASS
[NS-2-single-fail] target=T-JOB-02 state="single artificial inversion (terminateJobOk=false)" expect=FAIL actual=FAIL exit=0 -> PASS
[NS-3-multi-fail] target=T-JOB-02 state="multiple artificial inversions (assign/terminate/owner)" expect=FAIL actual=FAIL exit=0 -> PASS
[NS-4-insufficient] target=T-JOB-02 state="required field missing (jobPidListOk absent)" expect=INSUFFICIENT_EVIDENCE actual=INSUFFICIENT_EVIDENCE exit=0 -> PASS
[NS-5-not-verified] target=T-JOB-02 state="condition could not be observed (resumeOk=false)" expect=NOT_VERIFIED actual=NOT_VERIFIED exit=0 -> PASS
[NS-6-deferred] target=A0-CLEANUP state="cleanup postponed to reboot" expect=DEFERRED actual=DEFERRED exit=0 -> PASS

overall=PASS exit=0
