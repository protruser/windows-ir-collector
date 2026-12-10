#Requires -Version 5.1
<#
    Common.psm1
    결과 폴더, 시각 처리, 사용자 목록, 긴 경로, CSV·JSON 저장, 파일 복사, 레지스트리 읽기·변환,
    ErrorReason·상태 판정, 항목 실행 래퍼.
    불러오는 순서(고정): Log.psm1 → Tools.psm1 → Common.psm1 → Precheck.psm1
    이 모듈은 의존 모듈을 스스로 불러오지 않는다. Log.psm1이 없으면 불러올 때 바로 오류를 낸다.
    Tools.psm1은 RawCopy·도구 실행에만 쓰므로 실제로 호출할 때 확인한다.
#>

Set-StrictMode -Version 2.0

if (-not (Get-Command -Name 'Write-IRCollectionLog' -ErrorAction SilentlyContinue)) {
    throw 'Log.psm1을 먼저 불러오세요. 순서: Log.psm1 → Tools.psm1 → Common.psm1 → Precheck.psm1'
}

$script:IRContext = $null
$script:TargetUserLogged = $false
$script:CommonColumns = @('ObservedTime_UTC', 'ErrorReason')
$script:ErrorCodes = @('Restricted', 'AccessDenied', 'NotFound', 'SidNotResolved', 'QueryFailed', 'TargetAbsent', 'NotSupported')
$script:ItemErrorCodes = @('AccessDenied', 'QueryFailed', 'TargetAbsent', 'NotSupported')
$script:CollectRequiredKeys = @('Volumes', 'Users', 'Browsers', 'EventChannels', 'RecycleBin', 'ZoneIdentifier', 'PowerShellHistory', 'SetupApi', 'RegistryValues', 'Modules')
$script:Invariant = [Globalization.CultureInfo]::InvariantCulture

#region 설정·컨텍스트

<#
.SYNOPSIS
    config\collect.json 또는 config\tools.json을 읽는다.
.PARAMETER Name
    Collect 또는 Tools.
.PARAMETER RepoRoot
    저장소 루트 전체 경로.
.OUTPUTS
    PSCustomObject. 파일 없음·JSON 오류·필수 키 누락이면 예외(시작 단계 오류).
#>
function Get-IRConfig {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('Collect', 'Tools')][string]$Name,
        [Parameter(Mandatory = $true)][string]$RepoRoot
    )
    $fileName = if ($Name -eq 'Collect') { 'collect.json' } else { 'tools.json' }
    $path = Join-Path (Join-Path $RepoRoot 'config') $fileName
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "설정 파일이 없습니다: $path" }

    try {
        $config = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw ("설정 파일 JSON 오류: {0} ({1})" -f $path, $_.Exception.Message)
    }

    if ($Name -eq 'Collect') {
        $missing = @($script:CollectRequiredKeys | Where-Object { -not $config.PSObject.Properties[$_] })
        if ($missing.Count -gt 0) { throw ("collect.json 필수 키 누락: {0}" -f ($missing -join ', ')) }
    }
    else {
        if (-not $config.PSObject.Properties['Tools']) { throw 'tools.json에 Tools 배열이 없습니다.' }
    }
    return $config
}

<#
.SYNOPSIS
    실행 컨텍스트를 만들고 결과 루트 폴더와 80_report 로그 파일을 만든다.
.PARAMETER OutputPath
    -OutputPath로 받은 저장 위치(전체 경로, 이미 존재해야 함).
.PARAMETER CaseId
    사건 번호. 파일명에 쓸 수 없는 문자는 허용하지 않는다.
.PARAMETER RepoRoot
    저장소 루트 전체 경로(config 위치 기준).
.OUTPUTS
    컨텍스트 객체 {OutputRoot, RepoRoot, CaseId, RunId, HostName, StartTime, StartTime_UTC, Config, Tools}.
    루트 폴더가 이미 있거나 만들 수 없으면 예외(시작 단계 오류).
#>
function New-IRContext {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$OutputPath,
        [Parameter(Mandatory = $true)][string]$CaseId,
        [Parameter(Mandatory = $true)][string]$RepoRoot
    )
    if (-not [IO.Path]::IsPathRooted($OutputPath)) { throw "OutputPath는 전체 경로여야 합니다: $OutputPath" }
    if (-not (Test-Path -LiteralPath $OutputPath -PathType Container)) { throw "OutputPath가 없습니다: $OutputPath" }
    if ([string]::IsNullOrWhiteSpace($CaseId) -or $CaseId.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $CaseId.TrimEnd('.', ' ') -ne $CaseId) {
        throw "CaseId에 파일명으로 쓸 수 없는 문자가 있습니다: $CaseId"
    }

    $collect = Get-IRConfig -Name Collect -RepoRoot $RepoRoot
    $tools = Get-IRConfig -Name Tools -RepoRoot $RepoRoot

    $start = [DateTime]::UtcNow
    $hostName = $env:COMPUTERNAME
    $rootName = '{0}_{1}_{2}' -f $CaseId, $hostName, $start.ToString('yyyyMMddTHHmmssZ', $script:Invariant)
    $outputRoot = Join-Path $OutputPath $rootName
    if (Test-Path -LiteralPath $outputRoot) { throw "결과 폴더가 이미 있습니다: $outputRoot" }
    if (-not $PSCmdlet.ShouldProcess($outputRoot, '결과 루트 폴더 생성')) { return $null }
    [void][IO.Directory]::CreateDirectory($outputRoot)

    $runId = '{0}_{1}' -f $start.ToString('yyyyMMdd_HHmmss', $script:Invariant), ([guid]::NewGuid().ToString('N').Substring(0, 8))

    $toolMethods = @($tools.Tools | ForEach-Object {
            if ($_.PSObject.Properties['Method'] -and $_.Method) { [string]$_.Method }
        })
    Initialize-IRLog -OutputRoot $outputRoot -ExtraMethods $toolMethods
    if (Get-Command -Name 'Initialize-IRToolSet' -ErrorAction SilentlyContinue) {
        Initialize-IRToolSet -ToolsConfig $tools -ToolsDir (Join-Path (Join-Path $RepoRoot 'tools') 'bin') -WorkingDirectory $outputRoot
    }
    else {
        Write-Warning 'Tools.psm1이 로드되지 않았습니다. 외부 도구(RawCopy 등)를 쓰는 항목은 실패로 기록됩니다.'
    }
    $script:TargetUserLogged = $false

    $script:IRContext = [pscustomobject]@{
        OutputRoot    = $outputRoot
        RepoRoot      = $RepoRoot
        CaseId        = $CaseId
        RunId         = $runId
        HostName      = $hostName
        StartTime     = $start
        StartTime_UTC = ConvertTo-IRUtcString -DateTime $start
        Config        = $collect
        Tools         = $tools
    }
    return $script:IRContext
}

<#
.SYNOPSIS
    New-IRContext로 만든 컨텍스트를 돌려준다.
.OUTPUTS
    컨텍스트 객체. 초기화 전이면 예외.
#>
function Get-IRContext {
    [CmdletBinding()]
    param()
    if ($null -eq $script:IRContext) { throw 'New-IRContext를 먼저 호출하세요.' }
    return $script:IRContext
}

#endregion

#region 시각

<#
.SYNOPSIS
    DateTime을 UTC 문자열(yyyy-MM-ddTHH:mm:ss.fffZ)로 바꾼다.
.PARAMETER DateTime
    변환할 시각. $null이면 빈 문자열.
.PARAMETER AssumeKind
    Kind가 Unspecified일 때 간주할 기준(기본 Local).
.OUTPUTS
    문자열. 예외 없음.
#>
function ConvertTo-IRUtcString {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][AllowNull()][Nullable[datetime]]$DateTime,
        [ValidateSet('Local', 'Utc')][string]$AssumeKind = 'Local'
    )
    if ($null -eq $DateTime) { return '' }
    $dt = [datetime]$DateTime
    if ($dt.Kind -eq [DateTimeKind]::Unspecified) {
        $dt = [DateTime]::SpecifyKind($dt, [DateTimeKind]$AssumeKind)
    }
    return $dt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fff', $script:Invariant) + 'Z'
}

<#
.SYNOPSIS
    현재 시각을 UTC 문자열로 돌려준다(ObservedTime_UTC 등).
.OUTPUTS
    문자열.
#>
function Get-IRUtcNow {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    return ConvertTo-IRUtcString -DateTime ([DateTime]::UtcNow)
}

<#
.SYNOPSIS
    DateTime을 오프셋이 붙은 현지 시각 문자열로 바꾼다(system.json 전용).
.OUTPUTS
    '2026-12-01T11:30:00.123+09:00' 형식 문자열.
#>
function ConvertTo-IRLocalString {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][datetime]$DateTime,
        [ValidateSet('Local', 'Utc')][string]$AssumeKind = 'Local'
    )
    $dt = $DateTime
    if ($dt.Kind -eq [DateTimeKind]::Unspecified) {
        $dt = [DateTime]::SpecifyKind($dt, [DateTimeKind]$AssumeKind)
    }
    $offset = New-Object DateTimeOffset ($dt.ToLocalTime())
    return $offset.ToString('yyyy-MM-ddTHH:mm:ss.fffzzz', $script:Invariant)
}

<#
.SYNOPSIS
    여러 형태의 시각 값을 UTC DateTime으로 바꾼다.
.PARAMETER Value
    DateTime, DateTimeOffset, FILETIME(정수), WMI DMTF 문자열, ISO 등 날짜 문자열.
.PARAMETER AssumeKind
    시간대 정보가 없는 값의 기준(기본 Local).
.OUTPUTS
    UTC DateTime 또는 $null(값 없음, FILETIME 0, 1601년 이하, 변환 실패). 예외 없음.
#>
function ConvertTo-IRDateTime {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowNull()][AllowEmptyString()][object]$Value,
        [ValidateSet('Local', 'Utc')][string]$AssumeKind = 'Local'
    )
    if ($null -eq $Value) { return $null }
    $result = $null
    try {
        if ($Value -is [datetime]) {
            $dt = $Value
            if ($dt.Kind -eq [DateTimeKind]::Unspecified) { $dt = [DateTime]::SpecifyKind($dt, [DateTimeKind]$AssumeKind) }
            $result = $dt.ToUniversalTime()
        }
        elseif ($Value -is [DateTimeOffset]) {
            $result = $Value.UtcDateTime
        }
        elseif ($Value -is [long] -or $Value -is [int] -or $Value -is [uint64] -or $Value -is [uint32]) {
            $ft = [long]$Value
            if ($ft -gt 0) { $result = [DateTime]::FromFileTimeUtc($ft) }
        }
        elseif ($Value -is [string]) {
            $s = $Value.Trim()
            if ($s -eq '') { return $null }
            if ($s -match '^\d{14}\.\d{6}[+-]\d{3}$') {
                $result = [Management.ManagementDateTimeConverter]::ToDateTime($s).ToUniversalTime()
            }
            else {
                $style = [Globalization.DateTimeStyles]::AdjustToUniversal
                if ($AssumeKind -eq 'Local') { $style = $style -bor [Globalization.DateTimeStyles]::AssumeLocal }
                else { $style = $style -bor [Globalization.DateTimeStyles]::AssumeUniversal }
                $parsed = [datetime]::MinValue
                if ([datetime]::TryParse($s, $script:Invariant, $style, [ref]$parsed)) {
                    $result = [DateTime]::SpecifyKind($parsed, [DateTimeKind]::Utc)
                }
            }
        }
    }
    catch {
        $result = $null
    }
    if ($null -ne $result -and $result.Year -le 1601) { return $null }
    return $result
}

#endregion

#region 경로·폴더

<#
.SYNOPSIS
    260자 초과 경로를 .NET 파일 API가 처리할 수 있게 \\?\ 접두사를 붙인다.
.PARAMETER Path
    전체 경로.
.OUTPUTS
    248자 이상이면 \\?\ 또는 \\?\UNC\ 접두사 경로, 아니면 원래 경로. 예외 없음.
#>
function ConvertTo-IRLongPath {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$Path)
    if ($Path.StartsWith('\\?\')) { return $Path }
    if ($Path.Length -lt 248) { return $Path }
    if ($Path.StartsWith('\\')) { return '\\?\UNC\' + $Path.Substring(2) }
    return '\\?\' + $Path
}

<#
.SYNOPSIS
    결과 루트 기준 상대 경로를 전체 경로로 바꾼다.
.PARAMETER RelativePath
    예: '20_event_autorun\autorun\services.csv'. 드라이브로 시작하거나 '..'이 있으면 예외(호출 실수).
.OUTPUTS
    전체 경로(접두사 없음).
#>
function Resolve-IROutputPath {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$RelativePath)
    if ([IO.Path]::IsPathRooted($RelativePath)) { throw "결과 루트 기준 상대 경로여야 합니다: $RelativePath" }
    if (@($RelativePath -split '[\\/]') -contains '..') { throw "상대 경로에 '..'을 쓸 수 없습니다: $RelativePath" }
    $ctx = Get-IRContext
    return Join-Path $ctx.OutputRoot ($RelativePath -replace '/', '\')
}

<#
.SYNOPSIS
    결과 루트 아래에 폴더를 만든다(모듈 폴더, users\<사용자명>_<RID> 등).
.PARAMETER RelativePath
    결과 루트 기준 상대 경로.
.OUTPUTS
    만든 폴더의 전체 경로. 실패하면 $null과 Warning.
#>
function New-IROutputDirectory {
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$RelativePath)
    $full = Resolve-IROutputPath -RelativePath $RelativePath
    if (-not $PSCmdlet.ShouldProcess($full, '결과 폴더 생성')) { return $null }
    try {
        [void][IO.Directory]::CreateDirectory((ConvertTo-IRLongPath -Path $full))
        return $full
    }
    catch {
        Write-Warning ("폴더 생성 실패: {0} ({1})" -f $full, $_.Exception.Message)
        return $null
    }
}

<#
.SYNOPSIS
    사용자 폴더명 '<사용자명>_<RID>'를 만든다.
.DESCRIPTION
    사용자명: 계정 이름(PC\ 제외), 변환 실패 시 프로필 폴더 이름.
    고아 프로필: '<프로필 폴더 이름>_orphan'.
    파일명에 쓸 수 없는 문자는 '_'로 바꾼다.
.OUTPUTS
    문자열. 예외 없음.
#>
function Get-IRUserFolderName {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$UserName,
        [Parameter(Mandatory = $true)][string]$ProfilePath,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Rid,
        [switch]$Orphan
    )
    $profileLeaf = Split-Path -Path $ProfilePath -Leaf
    if ($Orphan) {
        $name = $profileLeaf + '_orphan'
    }
    else {
        $account = $UserName
        if ($account -match '\\') { $account = $account.Substring($account.LastIndexOf('\') + 1) }
        if ([string]::IsNullOrWhiteSpace($account)) { $account = $profileLeaf }
        $name = '{0}_{1}' -f $account, $Rid
    }
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $name = $name.Replace([string]$c, '_') }
    return $name
}

#endregion

#region 사용자

<#
.SYNOPSIS
    수집 대상 사용자 프로필 목록을 만든다.
.DESCRIPTION
    출처: HKLM ProfileList(읽기 전용) + ProfilesDirectory(C:\Users) 아래 폴더.
    ProfilesDirectory 아래 프로필만 대상(S-1-5-18/19/20 등 시스템 계정 제외), Exclude 이름 제외.
    ProfileList에 없고 폴더 안에 NTUSER.DAT가 있는 폴더는 고아 프로필로 포함한다(UserSid 빈 값, 'SidNotResolved: UserSid').
    ProfileList에 없고 NTUSER.DAT도 없는 폴더(일반 폴더)는 대상에서 빼고, 이름은 로그에만 남긴다.
    로그: 컨텍스트가 있으면 실행당 한 번 collection_log에 TR-03/target_users 행을 남긴다
    (RecordCount=대상 사용자 수, Reason=제외한 일반 폴더 목록).
.PARAMETER Exclude
    제외할 프로필 폴더 이름. 생략하면 collect.json Users.Exclude.
.OUTPUTS
    배열 {UserName, UserSid, Rid, ProfilePath, FolderName, HiveLoaded, IsOrphan, Label, ErrorReason}.
    Label: 로그 표기용(예: 'kim(S-1-5-21-...-1002)', 'old(orphan)').
    ProfileList 자체를 읽지 못하면 비종료 오류(Write-Error)를 내고 빈 배열을 돌려준다.
    호출할 때 -ErrorAction Stop을 주면 예외로 받아 FAILED 처리할 수 있다.
#>
function Get-IRTargetUser {
    [CmdletBinding()]
    [OutputType([object[]])]
    param([string[]]$Exclude)
    $startTime = Get-IRUtcNow

    if (-not $PSBoundParameters.ContainsKey('Exclude')) {
        $Exclude = @((Get-IRContext).Config.Users.Exclude)
    }

    $profileListPath = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $base = $null
    $plKey = $null
    try {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
        $plKey = $base.OpenSubKey($profileListPath, $false)
        if ($null -eq $plKey) { throw "ProfileList 키가 없습니다." }
        $profilesDir = [Environment]::ExpandEnvironmentVariables([string]$plKey.GetValue('ProfilesDirectory', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))
        if ([string]::IsNullOrWhiteSpace($profilesDir)) { throw 'ProfilesDirectory 값이 없습니다.' }
        $profilesDir = $profilesDir.TrimEnd('\')

        $registered = @{}
        foreach ($subName in $plKey.GetSubKeyNames()) {
            if ($subName -notmatch '^(S-1-[\d-]+?)(\.bak)?$') { continue }
            $sid = $Matches[1]
            $sub = $plKey.OpenSubKey($subName, $false)
            if ($null -eq $sub) { continue }
            try {
                $raw = [string]$sub.GetValue('ProfileImagePath', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            }
            finally { $sub.Dispose() }
            if ([string]::IsNullOrWhiteSpace($raw)) { continue }
            $path = [Environment]::ExpandEnvironmentVariables($raw).TrimEnd('\')
            $parent = Split-Path -Path $path -Parent
            if ($parent -ine $profilesDir) { continue }
            $key = $path.ToLowerInvariant()
            if ($registered.ContainsKey($key)) { continue }
            $registered[$key] = [pscustomobject]@{ Sid = $sid; Path = $path }
        }
    }
    catch {
        Write-Error -Message ("수집 대상 사용자 조회 실패: {0}" -f $_.Exception.Message) -Category ReadError
        return @()
    }
    finally {
        if ($plKey) { $plKey.Dispose() }
        if ($base) { $base.Dispose() }
    }

    $results = New-Object System.Collections.Generic.List[object]

    foreach ($entry in $registered.Values) {
        $leaf = Split-Path -Path $entry.Path -Leaf
        if ($Exclude -contains $leaf) { continue }

        $userName = ''
        $errorReason = ''
        try {
            $sidObj = New-Object Security.Principal.SecurityIdentifier ($entry.Sid)
            $userName = $sidObj.Translate([Security.Principal.NTAccount]).Value
        }
        catch {
            $userName = ''
            $errorReason = 'SidNotResolved: UserName'
        }

        $rid = $entry.Sid.Substring($entry.Sid.LastIndexOf('-') + 1)
        $hiveLoaded = $false
        $hku = $null
        try {
            $hku = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users, [Microsoft.Win32.RegistryView]::Registry64)
            $probe = $hku.OpenSubKey($entry.Sid, $false)
            if ($probe) { $hiveLoaded = $true; $probe.Dispose() }
        }
        catch { $hiveLoaded = $false }
        finally { if ($hku) { $hku.Dispose() } }

        $label = if ($userName) { '{0}({1})' -f ($userName.Substring($userName.LastIndexOf('\') + 1)), $entry.Sid } else { '{0}({1})' -f $leaf, $entry.Sid }

        $results.Add([pscustomobject]@{
                UserName    = $userName
                UserSid     = $entry.Sid
                Rid         = $rid
                ProfilePath = $entry.Path
                FolderName  = Get-IRUserFolderName -UserName $userName -ProfilePath $entry.Path -Rid $rid
                HiveLoaded  = $hiveLoaded
                IsOrphan    = $false
                Label       = $label
                ErrorReason = $errorReason
            })
    }

    # 고아 프로필: ProfilesDirectory 아래 폴더 중 ProfileList에 없고 NTUSER.DAT가 있는 것(정션·Exclude 제외)
    $skipped = New-Object System.Collections.Generic.List[string]
    try {
        $dirs = [IO.Directory]::GetDirectories($profilesDir)
    }
    catch {
        Write-Error -Message ("프로필 폴더 목록 조회 실패: {0} ({1})" -f $profilesDir, $_.Exception.Message) -Category ReadError
        $dirs = @()
    }
    foreach ($dir in $dirs) {
        $leaf = Split-Path -Path $dir -Leaf
        if ($Exclude -contains $leaf) { continue }
        if ($registered.ContainsKey($dir.TrimEnd('\').ToLowerInvariant())) { continue }
        try {
            $attr = [IO.File]::GetAttributes($dir)
            if (($attr -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
        }
        catch { continue }
        if (-not [IO.File]::Exists((Join-Path $dir 'NTUSER.DAT'))) {
            $skipped.Add($leaf)
            continue
        }

        $results.Add([pscustomobject]@{
                UserName    = ''
                UserSid     = ''
                Rid         = ''
                ProfilePath = $dir
                FolderName  = Get-IRUserFolderName -UserName '' -ProfilePath $dir -Rid '' -Orphan
                HiveLoaded  = $false
                IsOrphan    = $true
                Label       = '{0}(orphan)' -f $leaf
                ErrorReason = 'SidNotResolved: UserSid'
            })
    }

    $note = if ($skipped.Count -gt 0) { 'Excluded non-profile folders (no NTUSER.DAT): ' + ($skipped -join ', ') } else { '' }
    if ($null -ne $script:IRContext -and -not $script:TargetUserLogged) {
        $script:TargetUserLogged = $true
        Write-IRCollectionLog -ItemId 'TR-03' -ItemName 'target_users' -Source $profilesDir -StartTime_UTC $startTime -EndTime_UTC (Get-IRUtcNow) `
            -Status 'SUCCESS' -RecordCount $results.Count -Reason $note
    }
    elseif ($note) {
        Write-Verbose $note
    }

    return $results.ToArray()
}

#endregion

#region CSV·JSON 저장

# 목적: 행 객체(PSCustomObject 또는 해시테이블)에서 열 값을 꺼낸다.
# 입력: 행, 열 이름. 출력: 값 또는 $null.
function Get-IRRowValue {
    param($Row, [string]$Name)
    if ($Row -is [Collections.IDictionary]) {
        if ($Row.Contains($Name)) { return $Row[$Name] }
        return $null
    }
    $p = $Row.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

# 목적: 행 객체의 속성 이름 목록.
# 입력: 행. 출력: 문자열 배열.
function Get-IRRowPropertyName {
    param($Row)
    if ($Row -is [Collections.IDictionary]) { return @($Row.Keys | ForEach-Object { [string]$_ }) }
    return @($Row.PSObject.Properties | ForEach-Object { $_.Name })
}

# 목적: CSV 칸 문자열을 만든다(항상 큰따옴표, 내부 큰따옴표는 두 번).
# 입력: 값(문자열·숫자·bool). DateTime은 호출 실수로 보고 예외.
# 출력: "..." 문자열.
function ConvertTo-IRCsvField {
    param([AllowNull()][object]$Value, [string]$Column)
    if ($null -eq $Value) { return '""' }
    if ($Value -is [datetime] -or $Value -is [DateTimeOffset]) {
        throw ("{0} 열에 DateTime 값이 들어왔습니다. ConvertTo-IRUtcString으로 바꿔서 넘기세요." -f $Column)
    }
    if ($Value -is [bool]) { $text = if ($Value) { 'True' } else { 'False' } }
    else { $text = [Convert]::ToString($Value, $script:Invariant) }
    return '"' + $text.Replace('"', '""') + '"'
}

<#
.SYNOPSIS
    수집 데이터 CSV를 저장한다(UTF-8 BOM, 모든 값 큰따옴표, 열 순서 고정, 맨 끝 공통 열 2개).
.PARAMETER RelativePath
    결과 루트 기준 상대 경로.
.PARAMETER Columns
    문서에 정의된 열 이름·순서. ObservedTime_UTC, ErrorReason은 넣지 않는다(자동으로 붙음).
.PARAMETER Rows
    데이터 행(PSCustomObject 또는 해시테이블). ObservedTime_UTC가 없으면 저장 시각, ErrorReason이 없으면 빈 값.
.PARAMETER Status
    SUCCESS: 데이터 행 1개 이상. PARTIAL: 확보한 데이터 행(0행이면 열 제목만, 상태 표시 행 없음).
    EMPTY: 열 제목만. ABSENT·UNSUPPORTED·FAILED: 열 제목 + 상태 표시 행.
.PARAMETER ErrorReason
    ABSENT·UNSUPPORTED·FAILED일 때 필수. 항목 단위 코드(TargetAbsent, NotSupported, AccessDenied, QueryFailed)만.
.OUTPUTS
    {FullPath, RelativePath, RecordCount}. RecordCount는 데이터 행 수(상태 표시 행 제외).
    호출 실수(상태와 행 불일치, 정의되지 않은 열)는 예외. 디스크 쓰기 실패는 RecordCount=-1과 Warning.
#>
function Export-IRCsv {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$RelativePath,
        [Parameter(Mandatory = $true)][string[]]$Columns,
        [AllowNull()][AllowEmptyCollection()][object[]]$Rows = @(),
        [Parameter(Mandatory = $true)][ValidateSet('SUCCESS', 'EMPTY', 'ABSENT', 'UNSUPPORTED', 'PARTIAL', 'FAILED')][string]$Status,
        [string]$ErrorReason = ''
    )
    foreach ($c in $script:CommonColumns) {
        if ($Columns -contains $c) { throw "Columns에 공통 열 $c 를 넣지 마세요(자동으로 붙습니다)." }
    }
    $rowList = @($Rows | Where-Object { $null -ne $_ })
    $allColumns = @($Columns) + $script:CommonColumns

    switch ($Status) {
        'SUCCESS' {
            if ($rowList.Count -eq 0) { throw 'SUCCESS 상태인데 데이터 행이 없습니다. 0건이면 EMPTY(일부만 확보했으면 PARTIAL)를 쓰세요.' }
        }
        'PARTIAL' { }
        'EMPTY' {
            if ($rowList.Count -gt 0) { throw 'EMPTY 상태인데 데이터 행이 있습니다.' }
        }
        default {
            if ($rowList.Count -gt 0) { throw "$Status 상태에는 데이터 행을 넣지 않습니다." }
            if ($script:ItemErrorCodes -notcontains $ErrorReason) {
                throw ("{0} 상태의 ErrorReason은 항목 코드({1}) 중 하나여야 합니다: '{2}'" -f $Status, ($script:ItemErrorCodes -join ', '), $ErrorReason)
            }
        }
    }

    $now = Get-IRUtcNow
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append((@($allColumns | ForEach-Object { '"' + $_ + '"' }) -join ',')).Append("`r`n")

    if ($rowList.Count -gt 0) {
        $rowIndex = 0
        foreach ($row in $rowList) {
            $rowIndex++
            $unknown = @(Get-IRRowPropertyName -Row $row | Where-Object { $allColumns -notcontains $_ })
            if ($unknown.Count -gt 0) {
                throw ("{0}번째 행에 정의되지 않은 열이 있습니다: {1}" -f $rowIndex, ($unknown -join ', '))
            }
            $fields = foreach ($c in $allColumns) {
                $v = Get-IRRowValue -Row $row -Name $c
                if ($c -eq 'ObservedTime_UTC' -and [string]::IsNullOrEmpty([string]$v)) { $v = $now }
                if ($c -eq 'ErrorReason' -and $null -eq $v) { $v = '' }
                ConvertTo-IRCsvField -Value $v -Column $c
            }
            [void]$sb.Append(($fields -join ',')).Append("`r`n")
        }
    }
    elseif ($Status -in 'ABSENT', 'UNSUPPORTED', 'FAILED') {
        $fields = foreach ($c in $allColumns) {
            if ($c -eq 'ObservedTime_UTC') { '"' + $now + '"' }
            elseif ($c -eq 'ErrorReason') { '"' + $ErrorReason + '"' }
            else { '""' }
        }
        [void]$sb.Append(($fields -join ',')).Append("`r`n")
    }

    $full = Resolve-IROutputPath -RelativePath $RelativePath
    $count = $rowList.Count
    try {
        $parent = Split-Path -Path $full -Parent
        [void][IO.Directory]::CreateDirectory((ConvertTo-IRLongPath -Path $parent))
        [IO.File]::WriteAllText((ConvertTo-IRLongPath -Path $full), $sb.ToString(), (New-Object Text.UTF8Encoding $true))
    }
    catch {
        Write-Warning ("CSV 저장 실패: {0} ({1})" -f $full, $_.Exception.Message)
        $count = -1
    }
    return [pscustomobject]@{ FullPath = $full; RelativePath = $RelativePath; RecordCount = $count }
}

<#
.SYNOPSIS
    JSON 파일을 저장한다(UTF-8 BOM 없음, ConvertTo-Json -Depth 10, 전체 경로로 WriteAllText).
.PARAMETER RelativePath
    결과 루트 기준 상대 경로(예: '00_case\system.json'). 내부에서 전체 경로로 바꾼다.
.PARAMETER InputObject
    저장할 객체.
.OUTPUTS
    전체 경로. 실패하면 $null과 Warning.
#>
function Export-IRJson {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$RelativePath,
        [Parameter(Mandatory = $true)][object]$InputObject
    )
    $full = Resolve-IROutputPath -RelativePath $RelativePath
    try {
        $json = ConvertTo-Json -InputObject $InputObject -Depth 10
        $parent = Split-Path -Path $full -Parent
        [void][IO.Directory]::CreateDirectory((ConvertTo-IRLongPath -Path $parent))
        [IO.File]::WriteAllText((ConvertTo-IRLongPath -Path $full), $json, (New-Object Text.UTF8Encoding $false))
        return $full
    }
    catch {
        Write-Warning ("JSON 저장 실패: {0} ({1})" -f $full, $_.Exception.Message)
        return $null
    }
}

#endregion

#region 파일 복사

# 목적: 공유 읽기로 원본을 열어 대상에 새 파일로 복사한다(대상이 있으면 실패).
# 입력: 원본·대상 전체 경로. 출력: {Success, ErrorCode, Message}.
function Copy-IRFileStream {
    param([string]$Source, [string]$Destination)
    $in = $null; $out = $null; $created = $false
    try {
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $in = New-Object IO.FileStream ((ConvertTo-IRLongPath -Path $Source), [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
        $out = New-Object IO.FileStream ((ConvertTo-IRLongPath -Path $Destination), [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $created = $true
        $in.CopyTo($out)
        return [pscustomobject]@{ Success = $true; ErrorCode = ''; Message = '' }
    }
    catch {
        $ex = $_.Exception
        if ($ex.InnerException) { $ex = $ex.InnerException }
        if ($out) { $out.Dispose(); $out = $null }
        if ($created) { try { [IO.File]::Delete((ConvertTo-IRLongPath -Path $Destination)) } catch { Write-Verbose '부분 복사 파일 삭제 실패' } }
        return [pscustomobject]@{ Success = $false; ErrorCode = (Get-IRErrorCode -ErrorRecord $ex); Message = $ex.Message }
    }
    finally {
        if ($out) { $out.Dispose() }
        if ($in) { $in.Dispose() }
    }
}

# 목적: tools.json의 Role=RawFileCopy 도구로 원본을 복사한다.
# 입력: 원본 경로, 대상 전체 경로. 출력: {Success, ErrorCode, Message}.
function Copy-IRFileRaw {
    param([string]$Source, [string]$Destination)
    if (-not (Get-Command -Name Invoke-IRTool -ErrorAction SilentlyContinue)) {
        return [pscustomobject]@{ Success = $false; ErrorCode = 'QueryFailed'; Message = 'Invoke-IRTool(Tools.psm1)을 사용할 수 없습니다.' }
    }
    $outDir = Split-Path -Path $Destination -Parent
    $outName = Split-Path -Path $Destination -Leaf
    $r = Invoke-IRTool -Role 'RawFileCopy' -Parameters @{ Source = $Source; OutputDir = $outDir; OutputName = $outName }
    if (-not $r.Executed) {
        return [pscustomobject]@{ Success = $false; ErrorCode = $r.ErrorCode; Message = $r.Message }
    }
    if ($r.ExitCode -ne 0 -or -not [IO.File]::Exists((ConvertTo-IRLongPath -Path $Destination))) {
        $out = (([string]$r.StdErr).Trim() + ' ' + ([string]$r.StdOut).Trim()).Trim()
        if ($r.ExitCode -eq 0 -and -not $out) {
            # RawCopy는 관리자 권한이 없거나 원시 볼륨을 열지 못해도 아무것도 출력하지 않고 exit=0으로 끝난다.
            $msg = '결과 파일이 만들어지지 않음(exit=0, 출력 없음 — 관리자 권한·원시 볼륨 접근 실패 가능)'
        }
        else {
            $msg = 'RawCopy 실패: exit={0} {1}' -f $r.ExitCode, $out
        }
        # 실패했는데 부분 파일이 남아 있으면 지운다. 남겨 두면 다음 방식(일반 복사, CreateNew)이
        # '파일이 이미 있음'으로 함께 실패한다. Copy-IRFile이 시작 전에 대상이 없음을 확인하므로
        # 이 파일은 방금 RawCopy가 만든 것이다.
        $longDest = ConvertTo-IRLongPath -Path $Destination
        if ([IO.File]::Exists($longDest)) {
            try {
                [IO.File]::Delete($longDest)
                $msg += ' (부분 결과 파일 삭제함)'
            }
            catch {
                $msg += (' (부분 결과 파일 삭제 실패: {0})' -f $_.Exception.Message)
            }
        }
        return [pscustomobject]@{ Success = $false; ErrorCode = 'QueryFailed'; Message = $msg }
    }
    return [pscustomobject]@{ Success = $true; ErrorCode = ''; Message = '' }
}

<#
.SYNOPSIS
    원본 파일을 결과 폴더로 복사한다. 첫 방식이 실패하면 다른 방식으로 한 번 더 시도한다.
.PARAMETER SourcePath
    원본 전체 경로.
.PARAMETER RelativeDestination
    결과 루트 기준 대상 경로(파일명 포함). 이미 있으면 덮어쓰지 않고 실패.
.PARAMETER ItemId
    acquisition 기록용 항목 번호(FR-xx).
.PARAMETER OriginalName
    acquisition의 OriginalName. 생략하면 원본 파일명.
.PARAMETER Mode
    FileCopyFirst(기본): 일반 복사 → RawCopy.
    RawCopyFirst: 잠긴 파일(하이브, $MFT, $LogFile, Amcache, SRUM)용. RawCopy → 일반 복사.
.OUTPUTS
    {Success, Method, UsedFallback, SourcePath, OriginalName, OutputFile, ErrorCode, Message}.
    성공 시에만 acquisition에 한 행 기록(Status SUCCESS: FileCopy·RawCopy 모두 원본 바이트 그대로).
    상태 판정은 호출한 모듈이 한다. 예외 없음.
#>
function Copy-IRFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$RelativeDestination,
        [Parameter(Mandatory = $true)][ValidatePattern('^(FR|TR)-\d{2}$')][string]$ItemId,
        [string]$OriginalName,
        [ValidateSet('FileCopyFirst', 'RawCopyFirst')][string]$Mode = 'FileCopyFirst'
    )
    if (-not $PSBoundParameters.ContainsKey('OriginalName')) { $OriginalName = Split-Path -Path $SourcePath -Leaf }
    $result = [pscustomobject]@{
        Success = $false; Method = ''; UsedFallback = $false
        SourcePath = $SourcePath; OriginalName = $OriginalName; OutputFile = $RelativeDestination
        ErrorCode = ''; Message = ''
    }
    try {
        $dest = Resolve-IROutputPath -RelativePath $RelativeDestination
        $parent = Split-Path -Path $dest -Parent
        [void][IO.Directory]::CreateDirectory((ConvertTo-IRLongPath -Path $parent))
        if ([IO.File]::Exists((ConvertTo-IRLongPath -Path $dest))) {
            $result.ErrorCode = 'QueryFailed'; $result.Message = "대상 파일이 이미 있습니다: $dest"
            return $result
        }

        if ($Mode -eq 'FileCopyFirst' -and -not [IO.File]::Exists((ConvertTo-IRLongPath -Path $SourcePath))) {
            $result.ErrorCode = 'NotFound'; $result.Message = "원본 파일이 없습니다: $SourcePath"
            return $result
        }

        $order = if ($Mode -eq 'FileCopyFirst') { @('FileCopy', 'RawCopy') } else { @('RawCopy', 'FileCopy') }
        $messages = New-Object System.Collections.Generic.List[string]
        $codes = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $order.Count; $i++) {
            $method = $order[$i]
            $r = if ($method -eq 'FileCopy') { Copy-IRFileStream -Source $SourcePath -Destination $dest } else { Copy-IRFileRaw -Source $SourcePath -Destination $dest }
            if ($r.Success) {
                $result.Success = $true; $result.Method = $method; $result.UsedFallback = ($i -gt 0)
                $result.ErrorCode = ''; $result.Message = ($messages -join ' / ')
                Write-IRAcquisitionLog -ItemId $ItemId -SourcePath $SourcePath -OriginalName $OriginalName -OutputFile $RelativeDestination -Method $method -Status 'SUCCESS' -AcquiredTime_UTC (Get-IRUtcNow)
                return $result
            }
            $messages.Add(('{0}: {1}' -f $method, $r.Message))
            $codes.Add([string]$r.ErrorCode)
        }
        # 두 방식 모두 실패: AccessDenied > NotFound > QueryFailed 순으로 고른다.
        # (도구 미등록 NotSupported는 파일 복사 실패의 원인 코드로 쓰지 않고 Message에만 남긴다.)
        $result.ErrorCode = if ($codes.Contains('AccessDenied')) { 'AccessDenied' } elseif ($codes.Contains('NotFound')) { 'NotFound' } else { 'QueryFailed' }
        $result.Message = ($messages -join ' / ')
        return $result
    }
    catch {
        $result.ErrorCode = Get-IRErrorCode -ErrorRecord $_
        $result.Message = $_.Exception.Message
        return $result
    }
}

<#
.SYNOPSIS
    로드된 레지스트리 하이브를 reg save로 결과 폴더에 저장한다(RawCopy 실패 시 대체 방식, 발주처 Q7).
.DESCRIPTION
    원본 파일이 아니라 현재 레지스트리 내용을 새 하이브 파일로 쓴 사본이다. 그래서 확보 상태는 PARTIAL이다.
    대상 시스템의 레지스트리는 바꾸지 않는다(읽어서 결과 폴더에 파일로 쓰기만 함). reg load는 쓰지 않는다.
    로드되지 않은 하이브(로그인하지 않은 사용자의 NTUSER.DAT 등)는 저장할 수 없다.
.PARAMETER RegistryPath
    저장할 키. 'HKLM\SAM', 'HKLM\SYSTEM', 'HKU\.DEFAULT', 'HKU\<SID>', 'HKU\<SID>_Classes' 형식.
.PARAMETER RelativeDestination
    결과 루트 기준 대상 경로(파일명 포함). 이미 있으면 덮어쓰지 않고 실패.
.PARAMETER ItemId
    acquisition 기록용 항목 번호(FR-xx).
.PARAMETER OriginalName
    acquisition의 OriginalName(원본 하이브 파일 이름, 예: SAM).
.OUTPUTS
    {Success, Method('RegSave'), RegistryPath, OutputFile, ErrorCode, Message}.
    성공 시에만 acquisition에 한 행 기록(SourcePath=RegistryPath, Method RegSave, Status PARTIAL).
    reg.exe 출력은 언어마다 달라 오류 종류를 구분하지 않고 QueryFailed로 돌려준다(출력은 Message에). 예외 없음.
#>
function Save-IRRegistryHive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidatePattern('^(HKLM|HKU)\\.+')][string]$RegistryPath,
        [Parameter(Mandatory = $true)][string]$RelativeDestination,
        [Parameter(Mandatory = $true)][ValidatePattern('^(FR|TR)-\d{2}$')][string]$ItemId,
        [Parameter(Mandatory = $true)][string]$OriginalName
    )
    $result = [pscustomobject]@{
        Success = $false; Method = 'RegSave'; RegistryPath = $RegistryPath; OutputFile = $RelativeDestination
        ErrorCode = ''; Message = ''
    }
    $dest = $null
    try {
        $dest = Resolve-IROutputPath -RelativePath $RelativeDestination
        [void][IO.Directory]::CreateDirectory((Split-Path -Path $dest -Parent))
        if ([IO.File]::Exists($dest)) {
            $result.ErrorCode = 'QueryFailed'; $result.Message = "대상 파일이 이미 있습니다: $dest"
            return $result
        }

        $exe = Join-Path $env:SystemRoot 'System32\reg.exe'
        # /y: 대상 파일이 있을 때 확인 질문으로 멈추지 않게 한다(위에서 없는 것을 이미 확인함).
        # PS 5.1은 표준 오류의 빈 줄을 'System.Management.Automation.RemoteException' 문자열로 바꾸므로 걸러 낸다.
        $lines = & $exe save $RegistryPath $dest /y 2>&1 | ForEach-Object { [string]$_ } |
            Where-Object { $_ -and $_ -ne 'System.Management.Automation.RemoteException' }
        $code = $LASTEXITCODE
        $out = ((@($lines) -join ' ') -replace '\s+', ' ').Trim()

        if ($code -ne 0 -or -not [IO.File]::Exists($dest)) {
            $result.ErrorCode = 'QueryFailed'
            $result.Message = 'reg save 실패: exit={0} {1}' -f $code, $out
            if ([IO.File]::Exists($dest)) { try { [IO.File]::Delete($dest) } catch { Write-Verbose '부분 저장 파일 삭제 실패' } }
            return $result
        }

        $result.Success = $true
        Write-IRAcquisitionLog -ItemId $ItemId -SourcePath $RegistryPath -OriginalName $OriginalName -OutputFile $RelativeDestination `
            -Method 'RegSave' -Status 'PARTIAL' -AcquiredTime_UTC (Get-IRUtcNow)
        return $result
    }
    catch {
        $result.ErrorCode = Get-IRErrorCode -ErrorRecord $_
        $result.Message = $_.Exception.Message
        return $result
    }
}

#endregion

#region 레지스트리

<#
.SYNOPSIS
    문자열 배열을 JSON 배열 문자열로 만든다(Triggers, Actions, REG_MULTI_SZ).
.DESCRIPTION
    PS 5.1 ConvertTo-Json은 < > ' & 를 \u003c 등으로 바꾸므로 쓰지 않는다.
    큰따옴표, 역슬래시, 제어 문자만 이스케이프한다.
.OUTPUTS
    '["a","b"]'. 빈 배열은 '[]'. 예외 없음.
#>
function ConvertTo-IRJsonArray {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][AllowNull()][AllowEmptyCollection()][AllowEmptyString()][string[]]$Values)
    if ($null -eq $Values) { return '[]' }
    $items = foreach ($v in $Values) {
        $s = if ($null -eq $v) { '' } else { $v }
        $sb = New-Object Text.StringBuilder
        foreach ($ch in $s.ToCharArray()) {
            switch ($ch) {
                '"' { [void]$sb.Append('\"') }
                '\' { [void]$sb.Append('\\') }
                "`n" { [void]$sb.Append('\n') }
                "`r" { [void]$sb.Append('\r') }
                "`t" { [void]$sb.Append('\t') }
                default {
                    if ([int]$ch -lt 0x20) { [void]$sb.Append(('\u{0:x4}' -f [int]$ch)) }
                    else { [void]$sb.Append($ch) }
                }
            }
        }
        '"' + $sb.ToString() + '"'
    }
    return '[' + (@($items) -join ',') + ']'
}

<#
.SYNOPSIS
    레지스트리 값을 CSV용 문자열로 바꾼다.
.DESCRIPTION
    String·ExpandString: 원문 그대로(환경 변수를 펼치지 않은 값을 넘겨야 함).
    MultiString: JSON 배열. Binary·None·Unknown: 대문자 16진수(구분자 없음).
    DWord·QWord: 부호 없는 10진수.
.OUTPUTS
    문자열. 값이 $null이면 빈 문자열. 예외 없음.
#>
function ConvertTo-IRRegistryString {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][AllowNull()][object]$Value,
        [Parameter(Mandatory = $true)][Microsoft.Win32.RegistryValueKind]$Kind
    )
    if ($null -eq $Value) { return '' }
    try {
        switch ($Kind) {
            'MultiString' { return ConvertTo-IRJsonArray -Values ([string[]]$Value) }
            'DWord' { return [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$Value), 0).ToString($script:Invariant) }
            'QWord' { return [BitConverter]::ToUInt64([BitConverter]::GetBytes([long]$Value), 0).ToString($script:Invariant) }
            { $_ -in 'String', 'ExpandString' } { return [string]$Value }
            default {
                if ($Value -is [byte[]]) { return [BitConverter]::ToString($Value).Replace('-', '') }
                return [Convert]::ToString($Value, $script:Invariant)
            }
        }
    }
    catch {
        return [Convert]::ToString($Value, $script:Invariant)
    }
}

# 목적: 하이브 이름(LocalMachine/Users)을 KeyPath 표기 접두사로 바꾼다.
function Get-IRHivePrefix {
    param([string]$Hive)
    if ($Hive -eq 'LocalMachine') { return 'HKLM' }
    return 'HKU'
}

<#
.SYNOPSIS
    레지스트리 키의 값을 읽기 전용으로 읽는다(reg load 없이 현재 로드된 하이브만).
.PARAMETER Hive
    LocalMachine 또는 Users.
.PARAMETER SubKey
    하이브 아래 경로. Users면 'S-1-5-21-...\Software\...'.
.PARAMETER View
    Registry64(기본) 또는 Registry32. 32비트 경로는 WOW6432Node를 직접 지정하는 방식을 권장.
.PARAMETER ValueName
    읽을 값 이름. 생략하거나 $null·빈 값이면 모든 값(이름 없는 기본값만 따로 읽을 수는 없음, 전체 읽기에 포함됨).
.OUTPUTS
    {KeyFound, ErrorCode, Message, KeyPath('HKLM\...' 형식), Values=@({Name, Kind, Data, ErrorCode})}.
    Data는 ConvertTo-IRRegistryString 결과(환경 변수 펼치지 않음). 값 이름이 기본값이면 Name은 빈 문자열.
    키 없음: KeyFound=$false, ErrorCode=''. 거부: ErrorCode='AccessDenied'. 예외 없음.
#>
function Get-IRRegistryValue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('LocalMachine', 'Users')][string]$Hive,
        [Parameter(Mandatory = $true)][string]$SubKey,
        [ValidateSet('Registry64', 'Registry32')][string]$View = 'Registry64',
        [string]$ValueName
    )
    $result = [pscustomobject]@{
        KeyFound = $false; ErrorCode = ''; Message = ''
        KeyPath = ('{0}\{1}' -f (Get-IRHivePrefix -Hive $Hive), $SubKey.TrimStart('\'))
        Values = @()
    }
    $base = $null; $key = $null
    try {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]$Hive, [Microsoft.Win32.RegistryView]$View)
        $key = $base.OpenSubKey($SubKey.TrimStart('\'), $false)
        if ($null -eq $key) { return $result }
        $result.KeyFound = $true

        # ValueName이 $null·빈 값이면 값 전체를 읽는다(감싸는 함수가 -ValueName $null을 넘겨도 같은 동작).
        $selectOne = -not [string]::IsNullOrEmpty($ValueName)
        $names = if ($selectOne) { @($ValueName) } else { @($key.GetValueNames()) }
        $values = New-Object System.Collections.Generic.List[object]
        foreach ($n in $names) {
            try {
                $raw = $key.GetValue($n, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                if ($null -eq $raw -and $selectOne) { continue }
                $kind = $key.GetValueKind($n)
                $values.Add([pscustomobject]@{ Name = $n; Kind = [string]$kind; Data = (ConvertTo-IRRegistryString -Value $raw -Kind $kind); ErrorCode = '' })
            }
            catch {
                $values.Add([pscustomobject]@{ Name = $n; Kind = ''; Data = ''; ErrorCode = (Get-IRErrorCode -ErrorRecord $_) })
            }
        }
        $result.Values = $values.ToArray()
    }
    catch {
        $result.ErrorCode = Get-IRErrorCode -ErrorRecord $_
        $result.Message = $_.Exception.Message
    }
    finally {
        if ($key) { $key.Dispose() }
        if ($base) { $base.Dispose() }
    }
    return $result
}

<#
.SYNOPSIS
    레지스트리 키의 하위 키 이름 목록을 읽기 전용으로 가져온다.
.OUTPUTS
    {KeyFound, ErrorCode, Message, KeyPath, Names}. 예외 없음.
#>
function Get-IRRegistrySubKeyName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('LocalMachine', 'Users')][string]$Hive,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$SubKey,
        [ValidateSet('Registry64', 'Registry32')][string]$View = 'Registry64'
    )
    $result = [pscustomobject]@{
        KeyFound = $false; ErrorCode = ''; Message = ''
        KeyPath = ('{0}\{1}' -f (Get-IRHivePrefix -Hive $Hive), $SubKey.TrimStart('\')).TrimEnd('\')
        Names = @()
    }
    $base = $null; $key = $null
    try {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]$Hive, [Microsoft.Win32.RegistryView]$View)
        $key = if ($SubKey.Trim('\') -eq '') { $base } else { $base.OpenSubKey($SubKey.TrimStart('\'), $false) }
        if ($null -eq $key) { return $result }
        $result.KeyFound = $true
        $result.Names = @($key.GetSubKeyNames())
    }
    catch {
        $result.ErrorCode = Get-IRErrorCode -ErrorRecord $_
        $result.Message = $_.Exception.Message
    }
    finally {
        if ($key -and -not [object]::ReferenceEquals($key, $base)) { $key.Dispose() }
        if ($base) { $base.Dispose() }
    }
    return $result
}

#endregion

#region ErrorReason·상태 판정·항목 실행

<#
.SYNOPSIS
    예외를 ErrorReason 코드로 바꾼다.
.PARAMETER ErrorRecord
    ErrorRecord 또는 Exception.
.OUTPUTS
    'AccessDenied', 'NotFound', 'QueryFailed' 중 하나. 예외 없음.
    (Restricted, SidNotResolved, TargetAbsent, NotSupported는 호출한 쪽이 판단한다.)
#>
function Get-IRErrorCode {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][AllowNull()][object]$ErrorRecord)
    if ($null -eq $ErrorRecord) { return 'QueryFailed' }

    if ($ErrorRecord -is [Management.Automation.ErrorRecord]) {
        $cat = $ErrorRecord.CategoryInfo.Category
        $ex = $ErrorRecord.Exception
    }
    else {
        $cat = $null
        $ex = $ErrorRecord
    }

    $depth = 0
    while ($null -ne $ex -and $depth -lt 10) {
        $depth++
        if ($ex -is [UnauthorizedAccessException] -or $ex -is [Security.SecurityException]) { return 'AccessDenied' }
        if ($ex -is [IO.FileNotFoundException] -or $ex -is [IO.DirectoryNotFoundException] -or $ex -is [Management.Automation.ItemNotFoundException]) { return 'NotFound' }
        $hr = 0
        try { $hr = $ex.HResult } catch { $hr = 0 }
        if ($hr -eq -2147024891) { return 'AccessDenied' }                  # 0x80070005
        if ($hr -eq -2147024894 -or $hr -eq -2147024893) { return 'NotFound' } # 0x80070002, 0x80070003
        $nativeProp = $ex.PSObject.Properties['NativeErrorCode']
        if ($nativeProp) {
            $native = [string]$nativeProp.Value
            if ($native -eq 'AccessDenied' -or $native -eq '5') { return 'AccessDenied' }
            if ($native -eq 'NotFound' -or $native -eq '2' -or $native -eq '3') { return 'NotFound' }
        }
        $ex = $ex.InnerException
    }

    if ($cat -eq [Management.Automation.ErrorCategory]::PermissionDenied) { return 'AccessDenied' }
    if ($cat -eq [Management.Automation.ErrorCategory]::ObjectNotFound) { return 'NotFound' }
    return 'QueryFailed'
}

<#
.SYNOPSIS
    칸 단위 ErrorReason 항목들을 '; '로 잇는다.
.PARAMETER Entries
    'QueryFailed: Path' 같은 항목(또는 이미 '; '로 이은 문자열). 빈 값은 무시.
.OUTPUTS
    문자열. 정의되지 않은 코드가 있으면 예외(호출 실수).
#>
function Join-IRErrorReason {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][AllowNull()][AllowEmptyCollection()][AllowEmptyString()][string[]]$Entries)
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($e in @($Entries)) {
        if ([string]::IsNullOrWhiteSpace($e)) { continue }
        foreach ($p in ($e -split '; ')) {
            $p = $p.Trim()
            if ($p -eq '') { continue }
            $code = ($p -split ':', 2)[0].Trim()
            if ($script:ErrorCodes -notcontains $code) { throw "정의되지 않은 ErrorReason 코드: $p" }
            if (-not $parts.Contains($p)) { $parts.Add($p) }
        }
    }
    return ($parts -join '; ')
}

<#
.SYNOPSIS
    데이터 행의 ErrorReason을 보고 항목 상태를 정한다.
.DESCRIPTION
    필수 열에 대해 '<코드>: <필수열>'이 있고 코드가 Restricted가 아니면 PARTIAL.
    원본에 값이 없어 빈 칸(ErrorReason 없음)은 PARTIAL이 아니다.
.PARAMETER PartialItem
    항목 단위로 일부만 확보했거나 사본(RegSave 등)으로 확보한 경우.
.OUTPUTS
    'SUCCESS', 'EMPTY', 'PARTIAL'.
#>
function Resolve-IRItemStatus {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowNull()][AllowEmptyCollection()][object[]]$Rows = @(),
        [Parameter(Mandatory = $true)][string[]]$RequiredColumns,
        [switch]$PartialItem
    )
    $rowList = @($Rows | Where-Object { $null -ne $_ })
    if ($rowList.Count -eq 0) {
        if ($PartialItem) { return 'PARTIAL' }
        return 'EMPTY'
    }
    if ($PartialItem) { return 'PARTIAL' }
    foreach ($row in $rowList) {
        $er = [string](Get-IRRowValue -Row $row -Name 'ErrorReason')
        if ([string]::IsNullOrWhiteSpace($er)) { continue }
        foreach ($p in ($er -split '; ')) {
            $pair = $p -split ':', 2
            if ($pair.Count -lt 2) { continue }
            $code = $pair[0].Trim(); $col = $pair[1].Trim()
            if ($code -ne 'Restricted' -and $RequiredColumns -contains $col) { return 'PARTIAL' }
        }
    }
    return 'SUCCESS'
}

<#
.SYNOPSIS
    수집 항목 하나를 실행하고 collection_log에 한 행 남긴다. 예외를 밖으로 던지지 않는다.
.PARAMETER ScriptBlock
    @{Status; RecordCount; Reason; OutputFile} 형태의 결과를 마지막에 반환해야 한다.
    내부 명령은 -ErrorAction Stop으로 호출해 예외로 받는 것을 권장한다.
.PARAMETER FailureCsv
    @{RelativePath; Columns}. 예외로 끝나면 이 경로에 상태 표시 행이 들어간 CSV를 만든다.
.OUTPUTS
    없음.
#>
function Invoke-IRCollectionItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidatePattern('^(FR|TR)-\d{2}$')][string]$ItemId,
        [Parameter(Mandatory = $true)][string]$ItemName,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Source,
        [Parameter(Mandatory = $true)][scriptblock]$ScriptBlock,
        [hashtable]$FailureCsv
    )
    $start = Get-IRUtcNow
    $status = 'FAILED'; $count = 0; $reason = ''; $outputFile = ''
    try {
        $output = @(& $ScriptBlock)
        $r = $null
        for ($i = $output.Count - 1; $i -ge 0; $i--) {
            $o = $output[$i]
            if ($null -ne $o -and $null -ne (Get-IRRowValue -Row $o -Name 'Status')) { $r = $o; break }
        }
        if ($null -eq $r) { throw '항목 스크립트가 Status 결과를 반환하지 않았습니다.' }
        $status = [string](Get-IRRowValue -Row $r -Name 'Status')
        $countValue = Get-IRRowValue -Row $r -Name 'RecordCount'
        $count = if ($null -eq $countValue) { 0 } else { [long]$countValue }
        $reason = [string](Get-IRRowValue -Row $r -Name 'Reason')
        $outputFile = [string](Get-IRRowValue -Row $r -Name 'OutputFile')
        if ($count -lt 0) {
            $status = 'FAILED'; $count = 0
            if (-not $reason) { $reason = '결과 파일 저장 실패' }
        }
    }
    catch {
        $status = 'FAILED'; $count = 0
        $code = Get-IRErrorCode -ErrorRecord $_
        $reason = '{0}: {1}' -f $code, $_.Exception.Message
        if ($FailureCsv) {
            # 상태 표시 행에는 항목 단위 코드만 쓸 수 있다(NotFound·SidNotResolved·Restricted는 칸 단위 코드).
            $itemCode = if ($script:ItemErrorCodes -contains $code) { $code } else { 'QueryFailed' }
            try {
                $csv = Export-IRCsv -RelativePath $FailureCsv.RelativePath -Columns $FailureCsv.Columns -Status 'FAILED' -ErrorReason $itemCode
                if ($csv.RecordCount -ge 0) { $outputFile = $FailureCsv.RelativePath }
            }
            catch { $reason += (' / 상태 표시 CSV 저장 실패: ' + $_.Exception.Message) }
        }
    }
    try {
        Write-IRCollectionLog -ItemId $ItemId -ItemName $ItemName -Source $Source -StartTime_UTC $start -EndTime_UTC (Get-IRUtcNow) `
            -Status $status -RecordCount $count -Reason $reason -OutputFile $outputFile
    }
    catch {
        Write-Warning ("collection_log 기록 실패({0}/{1}): {2}" -f $ItemId, $ItemName, $_.Exception.Message)
    }
}

#endregion

Export-ModuleMember -Function @(
    'Get-IRConfig', 'New-IRContext', 'Get-IRContext',
    'ConvertTo-IRUtcString', 'Get-IRUtcNow', 'ConvertTo-IRLocalString', 'ConvertTo-IRDateTime',
    'ConvertTo-IRLongPath', 'Resolve-IROutputPath', 'New-IROutputDirectory', 'Get-IRUserFolderName',
    'Get-IRTargetUser',
    'Export-IRCsv', 'Export-IRJson',
    'Copy-IRFile', 'Save-IRRegistryHive',
    'ConvertTo-IRJsonArray', 'ConvertTo-IRRegistryString', 'Get-IRRegistryValue', 'Get-IRRegistrySubKeyName',
    'Get-IRErrorCode', 'Join-IRErrorReason', 'Resolve-IRItemStatus', 'Invoke-IRCollectionItem'
)
