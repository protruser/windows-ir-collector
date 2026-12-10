#Requires -Version 5.1
<#
    Precheck.psm1
    수집 전 점검(TR-02): 관리자 권한, OS 빌드(23H2·24H2 x64), PowerShell 64비트, 저장 경로,
    시스템 드라이브 저장 여부, 가용 공간(물리 메모리 + 여유분 2GB 이상, Get-IRMemoryRequiredByte).
    점검은 결과 루트를 만들기 전에 하므로 결과만 돌려주고, 로그 기록은 결과 루트를 만든 뒤
    Write-IRPrecheckLog로 한다(Log.psm1 필요).
    대상 시스템에 파일을 쓰지 않는다. 쓰기 시험은 OutputPath 안에서만 하고 바로 지운다.
#>

Set-StrictMode -Version 2.0

$script:SupportedBuilds = @{ 22631 = '23H2'; 26100 = '24H2' }
$script:Invariant = [Globalization.CultureInfo]::InvariantCulture
# raw 메모리 이미지는 주소 공간의 장치 예약 구간까지 채워 RAM보다 크다(시험: RAM 4.0GB → 5GiB).
# 사전 점검과 30_Memory가 같은 기준을 쓰도록 여유분을 여기 한 곳에 둔다.
$script:MemoryMarginBytes = [long]2GB

<#
.SYNOPSIS
    메모리 이미지 저장에 필요한 공간(바이트)을 계산한다. 사전 점검과 30_Memory가 함께 쓴다.
.PARAMETER PhysicalMemoryBytes
    물리 메모리 크기(Win32_ComputerSystem.TotalPhysicalMemory).
.OUTPUTS
    [long] 물리 메모리 + 여유분(2GB). 입력이 0 이하면 0(점검 불가).
#>
function Get-IRMemoryRequiredByte {
    [CmdletBinding()]
    [OutputType([long])]
    param([Parameter(Mandatory = $true)][long]$PhysicalMemoryBytes)
    if ($PhysicalMemoryBytes -le 0) { return [long]0 }
    return [long]($PhysicalMemoryBytes + $script:MemoryMarginBytes)
}

# 목적: 현재 시각을 UTC 문자열로(Common.psm1보다 먼저 쓰일 수 있어 내부에 둔다).
function Get-PrecheckUtcNow {
    return [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fff', $script:Invariant) + 'Z'
}

# 목적: 점검 결과 한 건을 만든다.
# 입력: 점검 이름, 출처, 통과 여부, 조치(Stop/Warn/SkipMemory, 통과하면 None으로 바뀜), 상세, 시작 시각.
# 출력: 결과 객체.
function ConvertTo-PrecheckResult {
    param([string]$Check, [string]$Source, [bool]$Passed, [string]$Action, [string]$Detail, [string]$Start)
    if ($Passed) { $Action = 'None' }
    return [pscustomobject]@{
        Check         = $Check
        Source        = $Source
        Passed        = $Passed
        Action        = $Action
        Detail        = $Detail
        StartTime_UTC = $Start
        EndTime_UTC   = (Get-PrecheckUtcNow)
    }
}

# 목적: 바이트 수를 읽기 쉬운 GB 문자열로.
function Format-PrecheckSize {
    param([double]$Bytes)
    return ('{0:N1} GB' -f ($Bytes / 1GB))
}

<#
.SYNOPSIS
    수집 전 점검을 모두 실행한다. 예외를 던지지 않는다.
.PARAMETER OutputPath
    -OutputPath로 받은 저장 위치.
.OUTPUTS
    {CanContinue, SkipMemory, Results}.
    CanContinue=$false: 중단 조건(관리자 권한 없음, 32비트 PowerShell, 저장 경로 없음·쓰기 불가)에 해당.
    SkipMemory=$true: 가용 공간이 물리 메모리 + 여유분보다 작거나 확인할 수 없음(메모리 수집만 건너뜀).
    Results: [{Check, Source, Passed, Action, Detail, StartTime_UTC, EndTime_UTC}]
      Action: None(통과), Stop(중단), Warn(경고 후 진행), SkipMemory(메모리 수집만 건너뜀).
#>
function Test-IRPrerequisite {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$OutputPath)

    $results = New-Object System.Collections.Generic.List[object]

    # 1. 관리자 권한(권한 상승된 토큰인지)
    $start = Get-PrecheckUtcNow
    try {
        $principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
        $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $detail = if ($isAdmin) { 'elevated administrator' } else { '관리자 권한으로 실행되지 않았습니다(권한 상승 필요).' }
        $results.Add((ConvertTo-PrecheckResult -Check 'admin' -Source 'WindowsPrincipal' -Passed $isAdmin -Action 'Stop' -Detail $detail -Start $start))
    }
    catch {
        $results.Add((ConvertTo-PrecheckResult -Check 'admin' -Source 'WindowsPrincipal' -Passed $false -Action 'Stop' -Detail ('권한 확인 실패: ' + $_.Exception.Message) -Start $start))
    }

    # 2. OS 빌드(23H2 22631, 24H2 26100, x64)
    $start = Get-PrecheckUtcNow
    $cvSource = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    try {
        $cv = Get-ItemProperty -LiteralPath 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $build = [int]$cv.CurrentBuildNumber
        $ubrProp = $cv.PSObject.Properties['UBR']
        $ubr = if ($ubrProp) { [string]$ubrProp.Value } else { '' }
        $dvProp = $cv.PSObject.Properties['DisplayVersion']
        $displayVersion = if ($dvProp) { [string]$dvProp.Value } else { '' }
        $is64 = [Environment]::Is64BitOperatingSystem
        $supported = $script:SupportedBuilds.ContainsKey($build) -and $is64
        $desc = 'build {0}.{1} ({2}, {3})' -f $build, $ubr, $displayVersion, $(if ($is64) { 'x64' } else { 'x86' })
        $detail = if ($supported) { $desc } else { '지원 대상(23H2 22631, 24H2 26100, x64)이 아닙니다: ' + $desc }
        $results.Add((ConvertTo-PrecheckResult -Check 'os_build' -Source $cvSource -Passed $supported -Action 'Warn' -Detail $detail -Start $start))
    }
    catch {
        $results.Add((ConvertTo-PrecheckResult -Check 'os_build' -Source $cvSource -Passed $false -Action 'Warn' -Detail ('OS 빌드 확인 실패: ' + $_.Exception.Message) -Start $start))
    }

    # 3. PowerShell 64비트 프로세스: 32비트면 System32 경로가 SysWOW64로 바뀌어 잘못된 자료를 정상인 것처럼 수집하게 되므로 중단한다.
    $start = Get-PrecheckUtcNow
    $is64Process = [Environment]::Is64BitProcess
    $ps64 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $detail = if ($is64Process) { '64-bit PowerShell' } else { "32비트 PowerShell에서 실행 중입니다(System32 경로가 SysWOW64로 바뀜). 64비트 PowerShell로 다시 실행하세요: $ps64" }
    $results.Add((ConvertTo-PrecheckResult -Check 'powershell_x64' -Source 'Environment.Is64BitProcess' -Passed $is64Process -Action 'Stop' -Detail $detail -Start $start))

    # 4. 저장 경로: 전체 경로, 존재, 쓰기 가능
    $start = Get-PrecheckUtcNow
    $pathOk = $false
    $fullPath = ''
    if ([string]::IsNullOrWhiteSpace($OutputPath) -or -not [IO.Path]::IsPathRooted($OutputPath)) {
        $results.Add((ConvertTo-PrecheckResult -Check 'output_path' -Source $OutputPath -Passed $false -Action 'Stop' -Detail "OutputPath는 전체 경로여야 합니다: '$OutputPath'" -Start $start))
    }
    else {
        try {
            $fullPath = [IO.Path]::GetFullPath($OutputPath)
            if (-not [IO.Directory]::Exists($fullPath)) {
                $results.Add((ConvertTo-PrecheckResult -Check 'output_path' -Source $fullPath -Passed $false -Action 'Stop' -Detail "OutputPath 폴더가 없습니다: $fullPath" -Start $start))
            }
            else {
                $probe = Join-Path $fullPath ('.irprecheck_{0}.tmp' -f ([guid]::NewGuid().ToString('N')))
                $fs = $null
                try {
                    $fs = New-Object IO.FileStream ($probe, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
                    $fs.WriteByte(0)
                    $pathOk = $true
                }
                finally {
                    if ($fs) { $fs.Dispose() }
                }
                $results.Add((ConvertTo-PrecheckResult -Check 'output_path' -Source $fullPath -Passed $true -Action 'Stop' -Detail 'writable' -Start $start))
            }
        }
        catch {
            $results.Add((ConvertTo-PrecheckResult -Check 'output_path' -Source $OutputPath -Passed $false -Action 'Stop' -Detail ('OutputPath에 쓸 수 없습니다: ' + $_.Exception.Message) -Start $start))
        }
    }

    if ($pathOk) {
        # 5. 시스템 드라이브 저장 여부(Q9: 외부 매체 저장 원칙)
        $start = Get-PrecheckUtcNow
        $root = [IO.Path]::GetPathRoot($fullPath)
        $sysRoot = $env:SystemDrive.TrimEnd('\') + '\'
        $onSystem = ($root -ieq $sysRoot)
        $detail = if ($onSystem) { "저장 경로가 시스템 드라이브($sysRoot)입니다. 외부 매체 저장이 원칙입니다(발주처 Q9)." } else { "output root $root" }
        $results.Add((ConvertTo-PrecheckResult -Check 'system_drive' -Source $fullPath -Passed (-not $onSystem) -Action 'Warn' -Detail $detail -Start $start))

        # 6. 가용 공간 >= 물리 메모리 + 여유분(30_Memory와 같은 기준)
        $start = Get-PrecheckUtcNow
        try {
            $ram = [double](Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory
            $free = $null
            try { $free = [double](New-Object IO.DriveInfo ($root)).AvailableFreeSpace } catch { $free = $null }
            if ($null -eq $free) {
                $detail = '가용 공간을 확인할 수 없습니다(물리 메모리 {0}). 메모리 수집을 건너뜁니다.' -f (Format-PrecheckSize -Bytes $ram)
                $results.Add((ConvertTo-PrecheckResult -Check 'free_space' -Source $root -Passed $false -Action 'SkipMemory' -Detail $detail -Start $start))
            }
            else {
                $required = Get-IRMemoryRequiredByte -PhysicalMemoryBytes ([long]$ram)
                $enough = ($free -ge $required)
                $detail = 'free {0} / required {1} (physical memory {2} + margin {3})' -f (Format-PrecheckSize -Bytes $free), (Format-PrecheckSize -Bytes $required), (Format-PrecheckSize -Bytes $ram), (Format-PrecheckSize -Bytes $script:MemoryMarginBytes)
                if (-not $enough) { $detail = '가용 공간이 메모리 이미지 필요 공간(물리 메모리 + 여유분)보다 작습니다. 메모리 수집을 건너뜁니다: ' + $detail }
                $results.Add((ConvertTo-PrecheckResult -Check 'free_space' -Source $root -Passed $enough -Action 'SkipMemory' -Detail $detail -Start $start))
            }
        }
        catch {
            $results.Add((ConvertTo-PrecheckResult -Check 'free_space' -Source $root -Passed $false -Action 'SkipMemory' -Detail ('가용 공간 확인 실패, 메모리 수집을 건너뜁니다: ' + $_.Exception.Message) -Start $start))
        }
    }

    $all = $results.ToArray()
    return [pscustomobject]@{
        CanContinue = -not ($all | Where-Object { -not $_.Passed -and $_.Action -eq 'Stop' })
        SkipMemory  = [bool]($all | Where-Object { -not $_.Passed -and $_.Action -eq 'SkipMemory' })
        Results     = $all
    }
}

<#
.SYNOPSIS
    점검 결과를 collection_log에 TR-02 행으로 남긴다(결과 루트와 로그를 만든 뒤 호출).
.DESCRIPTION
    ItemName: precheck_<점검 이름>.
    Status·Reason:
      통과                          SUCCESS,     Reason 빈 값
      경고(Warn, SkipMemory)        SUCCESS,     'WARNING: ...' 또는 'SKIP MEMORY: ...' (점검은 정상 종료, 수집 계속)
      OS 빌드 미지원                UNSUPPORTED, 'WARNING: ...'
      중단(Stop)                    FAILED,      'STOP: ...'
    80번 summary는 Reason 접두사로 경고·중단을 골라 맨 위에 표시한다.
.PARAMETER Precheck
    Test-IRPrerequisite 결과.
.OUTPUTS
    없음. Log.psm1이 없으면 예외(호출 순서 오류).
#>
function Write-IRPrecheckLog {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Precheck)
    if (-not (Get-Command -Name 'Write-IRCollectionLog' -ErrorAction SilentlyContinue)) {
        throw 'Log.psm1을 먼저 불러오세요. 순서: Log.psm1 → Tools.psm1 → Common.psm1 → Precheck.psm1'
    }
    $label = @{ Stop = 'STOP'; Warn = 'WARNING'; SkipMemory = 'SKIP MEMORY'; None = '' }
    foreach ($r in $Precheck.Results) {
        if ($r.Passed) { $status = 'SUCCESS'; $reason = '' }
        else {
            if ($r.Action -eq 'Stop') { $status = 'FAILED' }
            elseif ($r.Check -eq 'os_build') { $status = 'UNSUPPORTED' }
            else { $status = 'SUCCESS' }
            $reason = '{0}: {1}' -f $label[$r.Action], $r.Detail
        }
        Write-IRCollectionLog -ItemId 'TR-02' -ItemName ('precheck_' + $r.Check) -Source $r.Source `
            -StartTime_UTC $r.StartTime_UTC -EndTime_UTC $r.EndTime_UTC -Status $status -RecordCount 0 -Reason $reason
    }
}

Export-ModuleMember -Function Test-IRPrerequisite, Write-IRPrecheckLog, Get-IRMemoryRequiredByte
