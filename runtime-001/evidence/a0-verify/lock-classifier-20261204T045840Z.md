# Profile lock classifier unit test (20261204T045840Z UTC)

Verifies Test-ProfileOsLocked: only sharing-violation signatures count as
DEFERRED; plain permission failures stay FAIL.

Result: 5/5 PASS

- UsrClass.dat 中文错误 -> expect True
- CIM 中文占用 -> expect True
- 非提权普通失败 -> expect False
- 纯权限失败 -> expect False
- 英文占用 -> expect True