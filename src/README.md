# Sources of the merged binaries

- `propserial/propserial.c`: builds `module/tools/propserial` (see `build.sh`).
  From [kaixenberg/PropSerial](https://github.com/kaixenberg/PropSerial) v1, GPL-3.0.
- `servicehider/`: Java sources and Gradle config of `module/servicehider/`
  (`classes.dex` and the ZygoteLoader `*.so`), built from
  [kaixenberg/ServiceHiderZygisk](https://github.com/kaixenberg/ServiceHiderZygisk) v1.2
  (commit 9b0eb32 plus the local v1.2 changes) with `./gradlew assembleRelease`.
  ServiceHiderZygisk is a fork of [kukIux/ServiceHiderZygisk](https://github.com/kukIux/ServiceHiderZygisk), MIT.
