# RUNTIME-47 executor re-check

Generated: 20261204T052421Z (UTC)

Harness: F:\DSH\test_demo\runtime-001\impl\a0-probe-run.ps1

## Static checks

| check | result |
|---|---|
| no_keepaccount_parameter | PASS |
| no_keepaccount_docblock | PASS |
| no_keepaccount_branch | PASS |
| finally_cleanup_unconditional | PASS |
| cross01_requires_wait_object_0 | PASS |
| cross01_requires_exit_observed | PASS |
| cross01_rejects_259 | PASS |
| cross01_requires_zero_exit | PASS |
| cross01_timeout_is_not_pass | PASS |
| stdio_owner_captured_while_alive | PASS |
| stdio01_requires_all | PASS |
| stdio02_owner_captured_while_alive | PASS |
| stdio02_requires_all | PASS |
| job02_uses_queryinformationjobobject | PASS |
| job02_reads_pid_list_before | PASS |
| job02_reads_pid_list_after | PASS |
| job02_validates_resume_thread | PASS |
| job02_checks_each_captured_pid | PASS |
| job02_requires_empty_after | PASS |
| job02_unreadable_is_not_verified | PASS |
| job02_no_image_name_count | FAIL |
| job02_no_fixed_sleep_as_proof | PASS |
| cleanup_three_state | PASS |
| deferred_never_prints_a0_done | PASS |
| a0_done_only_after_cleanup_ok | PASS |
| emits_cross01_waitresult | PASS |
| emits_cross01_exitobserved | PASS |
| emits_stdio_exited | PASS |
| emits_job02_pid_arrays | PASS |
| emits_job02_jobpidlistok | PASS |
| emits_cleanup_full_fieldset | PASS |

## Behavioural checks (non-elevated, safe)

| check | result |
|---|---|
| normal_mode_aborts_not_elevated | PASS |
| normal_mode_created_no_evidence | PASS |
| cleanuponly_ran | PASS |
| cleanuponly_created_no_files | PASS |
| cleanuponly_reports_reason | PASS |
| cleanuponly_declares_fs_neutral | PASS |

Overall: FAILURES PRESENT

> Scope: static + non-elevated behaviour only. Cross-account behaviour is NOT proven here.
