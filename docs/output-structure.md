# 수집 결과 구조 및 형식 정의

## 수집 결과 구조

```
<사건번호>_<PC명>_<YYYYMMDDTHHMMSSZ>\
│
├─ 00_case\                                          FR-01
│   └─ system.json                                   사건 번호, 실행 ID, 호스트명, 에디션·버전·빌드,
│                                                    부팅 시각, 수집 시작·종료 시각(UTC+현지), 시간대,
│                                                    사용한 외부 도구(Tools)
│
├─ 10_volatile\                                      FR-02
│   ├─ processes.csv
│   ├─ tcp_connections.csv
│   ├─ udp_endpoints.csv
│   ├─ arp.csv
│   ├─ dns_cache.csv
│   ├─ routes.csv
│   ├─ logon_sessions.csv
│   ├─ smb_sessions.csv
│   ├─ smb_shares.csv
│   ├─ smb_open_files.csv
│   └─ netbios_cache.csv
│
├─ 20_event_autorun\                                 FR-04
│   ├─ evtx\
│   │   ├─ System.evtx
│   │   ├─ Security.evtx
│   │   ├─ Application.evtx
│   │   ├─ Microsoft-Windows-Windows Defender%4Operational.evtx
│   │   ├─ Windows PowerShell.evtx
│   │   ├─ Microsoft-Windows-PowerShell%4Operational.evtx
│   │   ├─ Microsoft-Windows-TerminalServices-LocalSessionManager%4Operational.evtx
│   │   ├─ Microsoft-Windows-WMI-Activity%4Operational.evtx
│   │   └─ Microsoft-Windows-Windows Firewall With Advanced Security%4Firewall.evtx
│   ├─ autorun\
│   │   ├─ services.csv
│   │   ├─ scheduled_tasks.csv
│   │   ├─ run_keys.csv
│   │   ├─ startup_folders.csv
│   │   ├─ winlogon.csv
│   │   ├─ wmi_subscriptions.csv
│   │   ├─ ifeo.csv
│   │   ├─ defender_exclusions.csv
│   │   ├─ proxy.csv
│   │   └─ hosts
│   └─ users\<사용자명>_<SID끝자리>\
│       └─ *_history.txt                             PSReadLine 폴더의 기록 파일 전체, 원래 이름 그대로
│                                                    (예: ConsoleHost_history.txt)
│
├─ 21_ntfs_registry\                                 FR-05
│   ├─ volumes\<드라이브>\                            예: C\, D\
│   │   ├─ MFT.bin                                   원래 이름 $MFT
│   │   ├─ UsnJrnl_J.bin                             원래 이름 $Extend\$UsnJrnl:$J
│   │   ├─ UsnJrnl_Max.bin                           원래 이름 $Extend\$UsnJrnl:$Max
│   │   ├─ LogFile.bin                               원래 이름 $LogFile
│   │   └─ Secure_SDS.bin                            원래 이름 $Secure:$SDS
│   ├─ hives\
│   │   ├─ SYSTEM, SYSTEM.LOG1, SYSTEM.LOG2
│   │   ├─ SOFTWARE, SOFTWARE.LOG1, SOFTWARE.LOG2
│   │   ├─ SAM, SAM.LOG1, SAM.LOG2
│   │   ├─ SECURITY, SECURITY.LOG1, SECURITY.LOG2
│   │   └─ DEFAULT, DEFAULT.LOG1, DEFAULT.LOG2
│   └─ users\<사용자명>_<SID끝자리>\
│       ├─ NTUSER.DAT, ntuser.dat.LOG1, ntuser.dat.LOG2
│       └─ UsrClass.dat, UsrClass.dat.LOG1, UsrClass.dat.LOG2
│
├─ 22_activity\                                      FR-06
│   ├─ system\
│   │   ├─ prefetch\                                 *.pf (원본 이름 그대로)
│   │   ├─ pca\                                      PcaAppLaunchDic.txt, PcaGeneralDb0.txt, PcaGeneralDb1.txt
│   │   │                                            (22H2 미만 빌드는 미지원으로 기록)
│   │   ├─ amcache\                                  Amcache.hve, Amcache.hve.LOG1, Amcache.hve.LOG2
│   │   ├─ srum\                                     SRUDB.dat (+ 같은 폴더의 로그 파일)
│   │   ├─ usb\                                      setupapi.dev.log
│   │   └─ registry_values\                          usb_devices.csv, shimcache.csv, bam_dam.csv (추출 시)
│   └─ users\<사용자명>_<SID끝자리>\
│       ├─ browser\
│       │   ├─ Edge\<프로필>\                        History, History-journal
│       │   ├─ Chrome\<프로필>\                      History, History-journal
│       │   └─ Firefox\<프로필>\                     places.sqlite, places.sqlite-wal
│       ├─ lnk\                                      *.lnk (원본 이름 그대로)
│       ├─ jumplist\
│       │   ├─ AutomaticDestinations\
│       │   └─ CustomDestinations\
│       ├─ recycle_bin\<드라이브>\                    예: C\, D\
│       │                                            $I* (기본), $R* (collect.json에서 켠 경우만)
│       ├─ registry_values\                          recentdocs.csv, shellbags.csv (추출 시)
│       └─ zone_identifier.csv                       탐색 범위: collect.json 지정 폴더
│                                                    (기본: Downloads, Desktop, Documents)
│
├─ 30_memory\                                        FR-03 (메모리 수집 도구 미정)
│   ├─ <이미지 파일>                                  파일 이름·형식은 도구 확정 후 정함
│   └─ memory_meta.json                              도구·버전·형식·시작/종료 시각·완료 여부
│
└─ 80_report\
    ├─ collection_log.csv                            항목·출처·시작/종료 시각·상태·사유·결과 파일
    ├─ acquisition.csv                               원본 위치·원래 이름·취득 방식(Method: RawCopy, RegSave, FileCopy, WevtutilExport, Query)
    │                                                메모리 도구용 Method 값은 도구 확정 후 추가
    ├─ summary.txt                                   맨 위: 개발용 설정으로 꺼진 모듈, 사전 점검 경고
    │                                                이어서: 상태별 건수, 실패·부분 수집 항목 요약
    └─ hashes.csv                                    결과 폴더 전체 파일의 SHA-256 목록(맨 마지막에 생성)
```

---

# 수집 결과 형식 정의 (최종)

## 1. 공통 규칙

### 1.1 파일 형식

- CSV: UTF-8 **BOM 있음**. 모든 CSV는 공통 저장 함수(`Common.psm1`)로만 저장한다.
- 공통 저장 함수는 데이터와 함께 **열 이름과 순서를 매개변수로 받는다.** 결과가 0건이어도 정해진 열 제목으로 파일을 만들기 위해서다.
- JSON: UTF-8 **BOM 없음**. 아래 두 가지를 지킨다.
  - `ConvertTo-Json`은 기본으로 2단계 깊이까지만 변환하므로, 반드시 `-Depth 10`을 지정한다.
  - 저장은 `[IO.File]::WriteAllText(전체경로, 내용, (New-Object Text.UTF8Encoding $false))`로 한다. 경로는 반드시 전체 경로로 넘긴다. 상대 경로를 쓰면 PowerShell 현재 위치가 아닌 다른 폴더에 저장될 수 있다.

### 1.2 공통 열

- 적용 범위: **80_report를 제외한 모든 수집 데이터 CSV**
- 위치: 맨 끝 두 열

| 열 | 내용 |
|---|---|
| `ObservedTime_UTC` | 해당 행을 조회한 시각 |
| `ErrorReason` | 사유 코드. 정상이면 빈 값 |

### 1.3 열 이름

- 영문으로 쓰고 띄어쓰기 없이 단어 첫 글자를 대문자로 쓴다(예: `RemotePort`).
- 같은 의미의 열은 파일이 달라도 같은 이름을 쓰고, 다른 의미의 열은 이름을 다르게 쓴다.
  - Windows 로그인 세션 번호: `SessionId`
  - SMB 세션 번호: `SmbSessionId`

### 1.4 사용자 관련 열

| 구분 | 열 | 적용 |
|---|---|---|
| 로컬 사용자 | `UserName`, `UserSid` | 프로세스 소유자, 로그인 세션, 사용자별 레지스트리·파일 등 이 PC의 사용자를 가리키는 경우 |
| 실행 계정 | `Account` | 서비스·예약 작업의 실행 계정. `LocalSystem`처럼 SID로 바로 바꿀 수 없는 계정 이름이 오므로 이름 그대로 기록 |
| 원격 접속자 | `ClientUserName` | SMB 세션·열린 파일의 원격 접속 사용자. 상대 PC 기준 이름 그대로 기록 |

SID를 조회할 수 없으면 `UserSid`는 비우고 ErrorReason에 `SidNotResolved: UserSid`를 기록한다.
SID는 있는데 계정 이름으로 바꿀 수 없으면 `UserName`은 비우고 ErrorReason에 `SidNotResolved: UserName`을 기록한다.

**사용자 폴더명 `<사용자명>_<SID끝자리>`**

- `<SID끝자리>`: RID(SID의 마지막 `-` 뒤 숫자, 예: `1001`)
- `<사용자명>`: 계정 이름(`PC01\kim` → `kim`). 계정 이름으로 바꿀 수 없으면 프로필 폴더 이름
- 고아 프로필(`C:\Users\` 아래 있으나 ProfileList에 없고, 폴더 안에 `NTUSER.DAT`가 있는 폴더): `<프로필 폴더 이름>_orphan`.
  `NTUSER.DAT`가 없는 일반 폴더는 대상에서 제외하고, 폴더 이름은 collection_log(`TR-03`, `target_users`)에만 남긴다. UserSid는 비우고 ErrorReason에 `SidNotResolved: UserSid`. 하이브가 로드되어 있지 않으므로 레지스트리 항목은 하이브 미로드 사용자로 처리한다.
- 파일명에 쓸 수 없는 문자는 `_`로 바꾼다.

### 1.5 값 표기

- 시각: UTC, ISO 8601, 밀리초 3자리(`2026-12-01T02:30:00.123Z`)
  - 원본이 초 단위까지만 있으면 `.000`으로 채운다.
  - 시각 열 이름은 `_UTC`로 끝낸다.
  - 현지 시각은 CSV에 넣지 않고 `system.json`에만 기록한다.
- 값 없음: 빈 칸
- 한 칸에 값이 여러 개: JSON 배열 문자열(예: `["a","b"]`). 아래 열에만 쓴다.
  - `Triggers`, `Actions` (scheduled_tasks.csv)
  - `ValueData` (레지스트리 값 형식이 REG_MULTI_SZ인 경우)
- 레지스트리 값(`ValueData` 등):
  - REG_SZ, REG_EXPAND_SZ: 원문 그대로(`%windir%` 같은 환경 변수를 펼치지 않음)
  - REG_MULTI_SZ: JSON 배열 문자열
  - REG_BINARY 등 바이너리 값: 구분자 없는 대문자 16진수 문자열(예: `01A0FF`)
  - REG_DWORD, REG_QWORD: 부호 없는 10진수
- 원본 값 보존: 수집한 값은 바꾸지 않는다. `=`, `+`, `-`, `@`로 시작하는 값도 그대로 둔다.

### 1.6 ErrorReason 사유 코드

| 코드 | 의미 | 쓰는 곳 |
|---|---|---|
| `Restricted` | 시스템 특성상 원래 조회가 제한되는 정보 | 칸 |
| `AccessDenied` | 예상하지 못한 권한 부족 | 칸, 항목 |
| `NotFound` | 참조 대상 없음(예: 실행 파일이 삭제됨) | 칸 |
| `SidNotResolved` | SID 변환 실패 | 칸 |
| `QueryFailed` | 그 밖의 조회 오류 | 칸, 항목 |
| `TargetAbsent` | 수집 대상 자체가 없음 | 항목 |
| `NotSupported` | 이 환경에서 지원하지 않음 | 항목 |

- 칸 단위 오류: `코드: 열이름` 형식. 여러 개면 `; `로 연결한다.
  - 예: `Restricted: Path; Restricted: CommandLine`
- 항목 전체 오류: 열 이름 없이 코드만 쓴다.
  - 예: `TargetAbsent`, `NotSupported`, `QueryFailed`
- 상세 오류 메시지는 ErrorReason에 쓰지 않고 `collection_log.csv`의 Reason에 남긴다.

## 2. 상태 기록 규칙

### 2.1 상태 6종 판단 기준

| 상태 | 기준 | 예시 |
|---|---|---|
| SUCCESS | 조회 성공, 결과 있음. 필수 열은 모두 채움(Restricted로 비운 것은 허용) | 보호 프로세스의 경로를 Restricted로 비움 |
| EMPTY | 조회 성공, 결과 0건 | SMB 세션 조회 성공, 접속 세션 없음 |
| ABSENT | 수집 대상 자체가 없음 | Firefox 미설치 |
| UNSUPPORTED | 이 환경에서 기능 자체를 지원하지 않음 | 22H2 미만 빌드의 PCA |
| PARTIAL | 아래 중 하나에 해당하는 경우 | |
| | 예상하지 못한 오류로 필수 열이 빈 행이 있음 | 일반 프로세스의 Name을 QueryFailed로 못 읽음 |
| | 항목 단위로 일부만 확보함 | 대상 파일 10개 중 7개만 복사 |
| | 원본이 아닌 사본(RegSave 등)으로 확보함 | RawCopy 실패로 reg save 사용 |
| FAILED | 시도했으나 오류로 확보하지 못함 | 파일 잠금, 명령 실행 오류 |

필수 열은 4장의 파일별 정의에 `필수:`로 표시한다.

- 파일 확보 판정 기준은 "원본 바이트를 그대로 확보했는가"다.
  - FileCopy 또는 RawCopy로 확보: SUCCESS. 일반 복사가 실패한 뒤 RawCopy로 확보한 경우도 SUCCESS다.
  - RegSave로 확보(원본이 아닌 사본) 또는 일부만 확보: PARTIAL
- 필수 열 규칙은 **조회에 실패해서** 칸이 빈 경우에만 적용한다. 원본에 값이 없으면 빈 칸으로 두고 ErrorReason도 비우며, 상태에 영향을 주지 않는다.
- 필수 열이 아닌 칸을 못 읽은 경우는 사유와 상관없이 SUCCESS다.
- 필수 열이 비었더라도 사유가 `Restricted`이면 SUCCESS다.
- `Restricted` 대상은 아래 목록으로 관리한다. 이 목록 밖의 경우는 Restricted로 처리하지 않는다.
  - PID 0(System Idle Process), PID 4(System), Registry, Memory Compression, Secure System 프로세스의 Path, CommandLine, UserName, UserSid

### 2.2 상태별 CSV 처리

| 상태 | CSV 내용 |
|---|---|
| SUCCESS | 확보한 데이터 행 |
| PARTIAL | 확보한 데이터 행(0행일 수 있음). 0행이면 열 제목만 쓰고 상태 표시 행은 넣지 않는다(예: HKLM 쪽 0건 + 하이브 미로드 사용자) |
| EMPTY | 열 제목만 |
| ABSENT, UNSUPPORTED, FAILED | 열 제목 + 상태 표시 행 한 줄. ObservedTime_UTC와 ErrorReason(코드만)을 채우고 나머지는 빈 칸 |

상태 표시 행은 데이터가 아닙니다. 그래서 `RecordCount`에 포함하지 않습니다. 실행 안내서에는 "필수 열이 모두 빈 칸이고 ErrorReason만 있는 행은 상태 표시 행이며 데이터가 아니다"라고 명시합니다.

### 2.3 CSV를 엑셀에서 열 때 (실행 안내서에 기재)

수집 데이터에는 공격자가 조작한 문자열이 있을 수 있습니다. `=`, `+`, `-`, `@`로 시작하는 값은 엑셀에서 수식으로 실행될 수 있으므로 다음 방법으로만 엽니다.

1. CSV 파일을 더블클릭으로 바로 열지 않는다.
2. 엑셀에서 [데이터] → [텍스트/CSV에서 가져오기]를 선택한다.
3. 미리보기 화면에서 [데이터 변환]을 눌러 모든 열의 형식을 텍스트로 지정한 뒤 불러온다.

## 3. 수집 범위 결정 사항 (팀 결정, 필요 시 발주처 확인)

| 항목 | 결정 |
|---|---|
| 네트워크 주소 체계 | TCP, UDP, 라우팅, 이웃(ARP) 정보 모두 IPv4·IPv6 포함. `AddressFamily` 열로 구분 |
| SMB 공유 | 기본 관리 공유(`C$`, `ADMIN$`, `IPC$` 등) 포함. 공격자가 내부 이동에 쓰는 대상이기 때문 |
| 로그인 세션 | 실제 로그인한 사용자 세션(콘솔, 원격 데스크톱)만 수집. 서비스용 인증 세션은 제외 |
| 레지스트리 사용자 구분 | HKCU 대신 `HKU`와 `UserSid`로 표기 |

## 4. 파일별 형식

모든 예시 값은 형식을 보여 주기 위한 가상의 값입니다.

### 상태별 행 모양 (모든 수집 CSV 공통)

**EMPTY**

```csv
"SmbSessionId","ClientComputerName","ClientUserName","Dialect","NumOpens","ObservedTime_UTC","ErrorReason"
```

**ABSENT / UNSUPPORTED / FAILED** (상태 표시 행)

```csv
"SmbSessionId","ClientComputerName","ClientUserName","Dialect","NumOpens","ObservedTime_UTC","ErrorReason"
"","","","","","2026-12-01T02:30:10.000Z","QueryFailed"
```

### 10_volatile (FR-02)

**processes.csv** — 필수: PID, PPID, Name

```csv
"PID","PPID","Name","Path","CommandLine","StartTime_UTC","UserName","UserSid","ObservedTime_UTC","ErrorReason"
"6120","4880","powershell.exe","C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe","powershell.exe -nop -w hidden","2026-12-01T02:10:44.512Z","PC01\kim","S-1-5-21-111-222-333-1001","2026-12-01T02:30:05.120Z",""
"4","0","System","","","2026-12-01T00:10:02.000Z","","","2026-12-01T02:30:05.120Z","Restricted: Path; Restricted: CommandLine; Restricted: UserName; Restricted: UserSid"
```

**tcp_connections.csv** — 필수: LocalAddress, LocalPort, State, PID

```csv
"AddressFamily","LocalAddress","LocalPort","RemoteAddress","RemotePort","State","PID","ProcessName","ObservedTime_UTC","ErrorReason"
"IPv4","192.168.0.15","51432","203.0.113.10","443","Established","6120","powershell.exe","2026-12-01T02:30:04.010Z",""
```

**udp_endpoints.csv** — 필수: LocalAddress, LocalPort, PID

```csv
"AddressFamily","LocalAddress","LocalPort","PID","ProcessName","ObservedTime_UTC","ErrorReason"
"IPv6","::","5353","2140","svchost.exe","2026-12-01T02:30:04.200Z",""
```

**arp.csv** — 필수: IPAddress, MACAddress

```csv
"AddressFamily","InterfaceIndex","InterfaceAlias","IPAddress","MACAddress","State","ObservedTime_UTC","ErrorReason"
"IPv4","12","Ethernet","192.168.0.1","00-11-22-33-44-55","Reachable","2026-12-01T02:30:06.000Z",""
```

**dns_cache.csv** — 필수: Name, RecordType

```csv
"Name","RecordType","Data","TimeToLive","ObservedTime_UTC","ErrorReason"
"update.example.com","A","203.0.113.10","243","2026-12-01T02:30:06.300Z",""
```

**routes.csv** — 필수: DestinationPrefix, NextHop

```csv
"AddressFamily","DestinationPrefix","NextHop","InterfaceIndex","InterfaceAlias","RouteMetric","ObservedTime_UTC","ErrorReason"
"IPv4","0.0.0.0/0","192.168.0.1","12","Ethernet","0","2026-12-01T02:30:06.500Z",""
```

**logon_sessions.csv** — 필수: UserName, SessionId, State

```csv
"UserName","UserSid","SessionId","SessionName","State","LogonTime_UTC","ObservedTime_UTC","ErrorReason"
"PC01\kim","S-1-5-21-111-222-333-1001","1","Console","Active","2026-12-01T00:12:30.000Z","2026-12-01T02:30:05.800Z",""
```

**smb_sessions.csv** — 필수: SmbSessionId, ClientComputerName

```csv
"SmbSessionId","ClientComputerName","ClientUserName","Dialect","NumOpens","ObservedTime_UTC","ErrorReason"
"8796093022209","192.168.0.33","PC02\admin","3.1.1","2","2026-12-01T02:30:04.500Z",""
```

**smb_shares.csv** — 필수: Name

```csv
"Name","Path","Description","ShareType","Special","ObservedTime_UTC","ErrorReason"
"C$","C:\","Default share","FileSystemDirectory","True","2026-12-01T02:30:04.600Z",""
```

- `Special`: 기본 관리 공유이면 True

**smb_open_files.csv** — 필수: FileId, Path

```csv
"FileId","SmbSessionId","Path","ClientComputerName","ClientUserName","ObservedTime_UTC","ErrorReason"
"1099511627845","8796093022209","C:\Users\kim\Documents\report.docx","192.168.0.33","PC02\admin","2026-12-01T02:30:04.700Z",""
```

**netbios_cache.csv** — 필수: Name, HostAddress

```csv
"Name","Type","HostAddress","Life","ObservedTime_UTC","ErrorReason"
"PC02","UNIQUE","192.168.0.33","540","2026-12-01T02:30:06.700Z",""
```

### 20_event_autorun\autorun (FR-04)

**services.csv** — 필수: Name, State, PathName

```csv
"Name","DisplayName","Description","State","StartMode","PathName","Account","ObservedTime_UTC","ErrorReason"
"WinUpdSvc","Windows Update Helper","","Running","Auto","C:\ProgramData\upd\svc.exe","LocalSystem","2026-12-01T02:40:01.100Z",""
```

**scheduled_tasks.csv** — 필수: TaskPath, TaskName, Actions

```csv
"TaskPath","TaskName","State","Author","Triggers","Actions","Account","LastRunTime_UTC","NextRunTime_UTC","ObservedTime_UTC","ErrorReason"
"\","Updater","Ready","PC01\kim","[""Logon"",""Daily 09:00""]","[""C:\\ProgramData\\upd\\run.exe -s""]","SYSTEM","2026-12-01T00:12:35.000Z","2026-12-02T00:00:00.000Z","2026-12-01T02:40:03.400Z",""
```

- `Triggers`, `Actions`: JSON 배열 문자열

**run_keys.csv** — 필수: KeyPath, ValueName, ValueData

```csv
"Hive","UserName","UserSid","KeyPath","ValueName","ValueData","ObservedTime_UTC","ErrorReason"
"HKU","PC01\kim","S-1-5-21-111-222-333-1001","Software\Microsoft\Windows\CurrentVersion\Run","OneDriveSync","C:\Users\kim\AppData\Roaming\sync.exe","2026-12-01T02:40:05.000Z",""
"HKLM","","","SOFTWARE\Microsoft\Windows\CurrentVersion\Run","SecurityHealth","%windir%\system32\SecurityHealthSystray.exe","2026-12-01T02:40:05.000Z",""
```

- `Hive`: `HKLM` 또는 `HKU`

**startup_folders.csv** — 필수: FolderPath, FileName

```csv
"Scope","UserName","UserSid","FolderPath","FileName","TargetPath","CreationTime_UTC","LastWriteTime_UTC","ObservedTime_UTC","ErrorReason"
"User","PC01\kim","S-1-5-21-111-222-333-1001","C:\Users\kim\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup","helper.lnk","C:\Users\Public\helper.exe","2026-11-30T15:02:11.000Z","2026-11-30T15:02:11.000Z","2026-12-01T02:40:06.000Z",""
```

- `Scope`: `AllUsers` 또는 `User`
- `TargetPath`: 바로가기(.lnk)의 실제 실행 대상

**winlogon.csv** — 필수: KeyPath, ValueName

```csv
"Hive","UserName","UserSid","KeyPath","ValueName","ValueData","ObservedTime_UTC","ErrorReason"
"HKLM","","","SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon","Userinit","C:\Windows\system32\userinit.exe,","2026-12-01T02:40:07.000Z",""
```

**wmi_subscriptions.csv** — 필수: ObjectType

```csv
"ObjectType","Name","ConsumerType","Query","Command","Filter","Consumer","ObservedTime_UTC","ErrorReason"
"Filter","UpdFilter","","SELECT * FROM __InstanceModificationEvent WITHIN 60 WHERE TargetInstance ISA 'Win32_PerfFormattedData_PerfOS_System'","","","","2026-12-01T02:40:08.000Z",""
"Consumer","UpdConsumer","CommandLineEventConsumer","","C:\ProgramData\upd\run.exe","","","2026-12-01T02:40:08.000Z",""
"Binding","","","","","UpdFilter","UpdConsumer","2026-12-01T02:40:08.000Z",""
```

- `ObjectType`: `Filter`, `Consumer`, `Binding`

**ifeo.csv** — 필수: KeyPath, ValueName

```csv
"KeyPath","ImageName","ValueName","ValueData","ObservedTime_UTC","ErrorReason"
"HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\sethc.exe","sethc.exe","Debugger","C:\Windows\System32\cmd.exe","2026-12-01T02:40:09.000Z",""
```

- `KeyPath`: 전체 키 경로 기록. IFEO는 공유 키(Windows 7 이후)라 64비트 경로만 기록, SilentProcessExit는 64비트·`WOW6432Node` 두 경로 모두 기록

**defender_exclusions.csv** — 필수: ExclusionType, Value

```csv
"ExclusionType","Value","ObservedTime_UTC","ErrorReason"
"Path","C:\ProgramData\upd","2026-12-01T02:40:10.000Z",""
```

- `ExclusionType`: `Path`, `Extension`, `Process`, `IpAddress`

**proxy.csv** — 필수: Scope

```csv
"Scope","UserName","UserSid","ProxyEnable","ProxyServer","ProxyOverride","AutoConfigURL","ObservedTime_UTC","ErrorReason"
"WinHTTP","","","False","","","","2026-12-01T02:40:11.000Z",""
"User","PC01\kim","S-1-5-21-111-222-333-1001","True","127.0.0.1:8080","<local>","","2026-12-01T02:40:11.000Z",""
```

- `Scope`: `WinHTTP`, `Machine`(HKLM 정책 프록시, `ProxySettingsPerUser=0`), `User`
- 레지스트리에 값 자체가 없으면 빈 칸(False로 추정하지 않음)

### 22_activity (FR-06)

**zone_identifier.csv** — 필수: FilePath, ZoneId

```csv
"UserName","UserSid","FilePath","ZoneId","ReferrerUrl","HostUrl","LastWriteTime_UTC","ObservedTime_UTC","ErrorReason"
"PC01\kim","S-1-5-21-111-222-333-1001","C:\Users\kim\Downloads\invoice.exe","3","https://mail.example.com/","https://files.example.net/invoice.exe","2026-11-30T14:58:40.000Z","2026-12-01T02:50:20.000Z",""
```

**registry_values\\\*.csv**: 추출 여부 확정 후 추가

## 5. 80_report (공통 열 없음)

**collection_log.csv**

```csv
"ItemId","ItemName","Source","StartTime_UTC","EndTime_UTC","Status","RecordCount","Reason","OutputFile"
"FR-02","processes","Win32_Process","2026-12-01T02:30:05.000Z","2026-12-01T02:30:05.900Z","SUCCESS","142","","10_volatile\processes.csv"
"FR-02","smb_sessions","Get-SmbSession","2026-12-01T02:30:04.400Z","2026-12-01T02:30:04.500Z","EMPTY","0","","10_volatile\smb_sessions.csv"
"FR-06","Firefox","C:\Users\kim\AppData\Roaming\Mozilla\Firefox\Profiles","2026-12-01T02:51:00.000Z","2026-12-01T02:51:00.010Z","ABSENT","0","Firefox profile directory not found",""
```

- `ItemId`: 명세서 항목 번호(예: `FR-04`)
- `ItemName`: 세부 항목(예: `services`, `Security.evtx`)
- `RecordCount`: 실제 수집한 데이터 행 수, 파일 복사 항목은 복사한 파일 수. 상태 표시 행은 포함하지 않는다.
  - 예외: EVTX 항목은 이벤트 건수(`wevtutil gli`의 `numberOfLogRecords`)
  - EVTX는 내보내기 직전의 `numberOfLogRecords` 기준이다. 내보내는 사이에 쌓인 이벤트 때문에 파일 속 건수가 조금 더 많을 수 있다.
- `Reason`: 상세 오류 메시지. 외부 도구 실행이 실패한 경우에만 종료 코드와 오류 메시지를 함께 적는다(성공한 도구 정보는 system.json의 `Tools`).
- 개발용 설정(`collect.json`의 `Modules`)으로 꺼진 모듈: 모듈당 한 행, Status `UNSUPPORTED`, Reason `module disabled by config (development only)`
- 사전 점검 결과(경고 포함): ItemId `TR-02`, ItemName `precheck_<점검 이름>`으로 점검 항목당 한 행

  | 점검 결과 | Status | Reason |
  |---|---|---|
  | 통과 | `SUCCESS` | 빈 값 |
  | 경고 후 진행(저장 경로가 시스템 드라이브 등) | `SUCCESS` | `WARNING: <상세>` |
  | 공간 부족으로 메모리 수집만 생략 | `SUCCESS` | `SKIP MEMORY: <상세>` |
  | OS 빌드 미지원(경고 후 진행) | `UNSUPPORTED` | `WARNING: <상세>` |
  | 중단(관리자 권한 없음, 32비트 PowerShell, 저장 경로 없음·쓰기 불가) | `FAILED` | `STOP: <상세>` |

  경고는 점검 자체가 정상으로 끝났고 수집도 계속되므로 FAILED로 집계하지 않는다. summary.txt는 Reason 접두사(`WARNING:`, `SKIP MEMORY:`, `STOP:`)로 골라 맨 위에 표시한다.

**summary.txt**

- 맨 위에 아래 내용을 눈에 띄게 표시한다(해당하는 경우).
  - `개발용 설정으로 꺼진 모듈이 있음: <모듈 목록>`
  - 사전 점검 경고·중단(collection_log의 TR-02 행 중 Reason이 `WARNING:`, `SKIP MEMORY:`, `STOP:`으로 시작하는 것)
- 이어서 상태별 건수, 실패·부분 수집 항목 요약

**acquisition.csv**

```csv
"ItemId","SourcePath","OriginalName","OutputFile","Method","Status","AcquiredTime_UTC"
"FR-05","C:\Windows\System32\config\SYSTEM","SYSTEM","21_ntfs_registry\hives\SYSTEM","RawCopy","SUCCESS","2026-12-01T02:45:10.000Z"
"FR-05","C:\$Extend\$UsnJrnl:$J","$Extend\$UsnJrnl:$J","21_ntfs_registry\volumes\C\UsnJrnl_J.bin","RawCopy","SUCCESS","2026-12-01T02:45:40.000Z"
"FR-04","Microsoft-Windows-WMI-Activity/Operational","Microsoft-Windows-WMI-Activity%4Operational.evtx","20_event_autorun\evtx\Microsoft-Windows-WMI-Activity%4Operational.evtx","WevtutilExport","SUCCESS","2026-12-01T02:38:02.000Z"
```

- `Method`: `RawCopy`, `RegSave`, `FileCopy`, `WevtutilExport`, `Query` 중 하나. 메모리 수집 도구용 값은 도구가 정해지면 추가한다.
- 실제로 복사·내보낸 파일만 기록한다. 원래 없을 수 있는 보조 파일(-wal, -journal, .LOG1, .LOG2)이 없으면 기록하지 않는다.
- acquisition의 Status는 파일 확보 결과이며, 항목 상태와 다를 수 있다. 예: 0건 EVTX는 collection_log EMPTY, acquisition SUCCESS

**hashes.csv**

```csv
"RelativePath","SizeBytes","Sha256","HashedTime_UTC","Error"
"10_volatile\processes.csv","48213","9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08","2026-12-01T03:02:10.120Z",""
"30_memory\memory.raw","17179869184","2C26B46B68FFC68FF99B453C1D30413413422D706483BFA0F98A5E886266E7AE","2026-12-01T03:03:41.500Z",""
```

- 목적: 수집 직후 결과물의 무결성 확인(전달·보관 뒤 다시 계산해 비교).
- 수집과 summary.txt 작성이 모두 끝난 뒤 맨 마지막에 만든다. 이후에는 결과 폴더에 아무것도 쓰지 않는다.
- 대상: 결과 루트 아래 모든 파일(collection_log.csv, acquisition.csv, summary.txt 포함). hashes.csv 자신은 제외.
- `RelativePath`: 결과 루트 기준 상대 경로, 정렬 순. `Sha256`: 대문자 16진수.
- `Error`: 해시를 계산하지 못한 파일만 오류 메시지(이때 `Sha256`은 빈 값). 이 단계는 collection_log에 행을 남기지 않는다(남기면 collection_log의 해시가 달라지므로).

## 6. JSON

**00_case\\system.json**

| 키 | 내용 |
|---|---|
| `CaseId` | 사건 번호 |
| `RunId` | 실행 ID (`YYYYMMDD_HHMMSS_<UUID 8자리>`) |
| `ScriptVersion` | 수집 스크립트 버전 |
| `HostName` | 호스트명 |
| `Edition`, `Version`, `Build` | Windows 에디션, 버전(예: 23H2), 빌드(예: 22631.4460) |
| `TimeZone` | 시간대 이름과 UTC 오프셋 |
| `BootTime_UTC`, `BootTime_Local` | 부팅 시각 |
| `CollectStart_UTC`, `CollectStart_Local` | 수집 시작 시각 |
| `CollectEnd_UTC`, `CollectEnd_Local` | 수집 종료 시각 |
| `Tools` | 이번 실행에서 해시를 확인하고 사용한 외부 도구 목록. `[{ "Name", "Version", "Sha256", "Verified": true/false }]`. 사용한 도구가 없으면 `[]` |

`_Local` 값은 오프셋을 포함한다(예: `2026-12-01T11:30:00.000+09:00`).

**30_memory\\memory_meta.json** (메모리 수집 도구 미정. 키 구성은 도구와 무관하게 유지)

| 키 | 내용 |
|---|---|
| `Tool`, `ToolVersion` | 사용 도구와 버전 |
| `ImageFormat` | 이미지 형식 |
| `StartTime_UTC`, `EndTime_UTC` | 수집 시작·종료 시각 |
| `Completed` | 완료 여부(true/false). 중단본은 false |
| `OutputFile` | 이미지 파일 이름 |
| `FileSizeBytes` | 이미지 크기 |
| `PhysicalMemoryBytes` | 실제 RAM 크기. FileSizeBytes와 비교해 이미지가 잘렸는지 확인하는 기준 |
