#Requires -Version 5.1
<#
.SYNOPSIS
    Windows 11 침해사고 초동대응 자료 수집 메인.
.DESCRIPTION
    사전 점검 → 결과 루트·로그 생성 → 모듈 실행(발주처 Q10 순서) → 리포트 → 결과 파일 SHA-256 목록.
    수집 순서는 이 파일의 $script:ModulePlan에서만 정한다.
    각 모듈 파일은 함수 안에서 dot-source해 그 함수 범위에서만 정의되게 한다. 그래서 여러 모듈이
    같은 진입 함수 이름(Invoke-IRModule)을 써도 서로 덮어쓰지 않고, 모듈의 Set-StrictMode도 밖으로 새지 않는다.
.PARAMETER OutputPath
    결과를 저장할 폴더 전체 경로(외부 매체 권장, 이미 존재해야 함). 그 아래에 <사건번호>_<PC명>_<시각>\ 폴더가 생긴다.
.PARAMETER CaseId
    사건 번호. 파일명에 쓸 수 없는 문자는 허용하지 않는다.
.PARAMETER MemoryTimeoutSeconds
    메모리 수집 도구 시간 제한(초). 0이면 무제한. 기본 1800.
.OUTPUTS
    {OutputRoot, Stopped, HashManifest, HashedFiles, HashFailures}. 종료 코드: 0 수집 완료, 1 시작 단계 중단.
.EXAMPLE
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "E:\windows-ir-collector\Invoke-IRCollect.ps1" -OutputPath "E:\evidence" -CaseId "IR-2026-001"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutputPath,
    [Parameter(Mandatory = $true)][string]$CaseId,
    [ValidateRange(0, 86400)][int]$MemoryTimeoutSeconds = 1800
)

Set-StrictMode -Version 2.0

# lib 불러오기: 순서 고정(Log → Tools → Common → Precheck). lib 모듈은 서로를 자동으로 불러오지 않는다.
foreach ($m in 'Log', 'Tools', 'Common', 'Precheck') { Import-Module (Join-Path $PSScriptRoot "lib\$m.psm1") -Force -DisableNameChecking }

# 수집 순서(발주처 Q10). Key는 collect.json Modules의 키이자 modules\<Key>.ps1 파일명.
# Entry: 모듈 진입 함수. Invoke-IRModule은 -Context, 10·30은 각자 정한 매개변수로 호출한다.
$script:ModulePlan = @(
    @{ Key = '00_Case'; ItemId = 'FR-01'; Entry = 'Invoke-IRModule' }
    @{ Key = '30_Memory'; ItemId = 'FR-03'; Entry = 'Invoke-IRMemory' }
    @{ Key = '10_Volatile'; ItemId = 'FR-02'; Entry = 'Invoke-IRVolatile' }
    @{ Key = '20_EventAutorun'; ItemId = 'FR-04'; Entry = 'Invoke-IRModule' }
    @{ Key = '21_NtfsRegistry'; ItemId = 'FR-05'; Entry = 'Invoke-IRModule' }
    @{ Key = '22_Activity'; ItemId = 'FR-06'; Entry = 'Invoke-IRModule' }
    @{ Key = '80_Report'; ItemId = ''; Entry = 'Invoke-IRModule' }
)

# 목적: 모듈 단위 결과(꺼짐·미구현·예외)를 collection_log에 한 행 남긴다. ItemId가 없으면(80_Report) Warning만.
# 입력: 모듈 계획 항목, 시작 시각, 상태, 사유. 출력: 없음.
function Write-IRModuleLog {
    param([hashtable]$Module, [string]$Start, [string]$Status, [string]$Reason)
    if (-not $Module.ItemId) {
        Write-Warning ('{0}: {1} {2}' -f $Module.Key, $Status, $Reason)
        return
    }
    try {
        Write-IRCollectionLog -ItemId $Module.ItemId -ItemName ('module_' + $Module.Key) -Source ('modules\' + $Module.Key + '.ps1') `
            -StartTime_UTC $Start -EndTime_UTC (Get-IRUtcNow) -Status $Status -RecordCount 0 -Reason $Reason
    }
    catch { Write-Warning ('collection_log 기록 실패({0}): {1}' -f $Module.Key, $_.Exception.Message) }
}

# 목적: collect.json Modules에서 모듈이 켜져 있는지 확인한다. 키가 없으면 켜진 것으로 본다.
# 입력: 설정 객체, 모듈 키. 출력: bool.
function Test-IRModuleEnabled {
    param($Config, [string]$Key)
    $modules = $Config.PSObject.Properties['Modules']
    if (-not $modules -or $null -eq $modules.Value) { return $true }
    $p = $modules.Value.PSObject.Properties[$Key]
    if (-not $p) { return $true }
    return [bool]$p.Value
}

# 목적: 모듈 파일 하나를 이 함수 범위 안에서 불러와 진입 함수를 호출한다. 예외를 밖으로 던지지 않는다.
# 입력: 모듈 계획 항목, 컨텍스트, 사전 점검 결과, 메모리 시간 제한. 출력: 없음.
function Invoke-IRModuleFile {
    param([hashtable]$Module, [pscustomobject]$Context, [object]$Precheck, [int]$MemoryTimeoutSeconds)
    $start = Get-IRUtcNow
    $path = Join-Path (Join-Path $Context.RepoRoot 'modules') ($Module.Key + '.ps1')

    if (-not (Test-IRModuleEnabled -Config $Context.Config -Key $Module.Key)) {
        Write-IRModuleLog -Module $Module -Start $start -Status 'UNSUPPORTED' -Reason 'module disabled by config (development only)'
        return
    }
    $source = ''
    if ([IO.File]::Exists($path)) { $source = [IO.File]::ReadAllText($path) }
    if ($source -notmatch ('(?im)^\s*function\s+{0}\b' -f [regex]::Escape($Module.Entry))) {
        Write-IRModuleLog -Module $Module -Start $start -Status 'UNSUPPORTED' -Reason ('module not implemented: {0} has no {1}' -f $path, $Module.Entry)
        return
    }

    Write-Verbose ('{0} 시작' -f $Module.Key)
    try {
        # dot-source: 이 함수 범위에만 정의된다(함수가 끝나면 사라짐).
        . $path
        # 모듈이 흘린 출력이 메인 결과 객체에 섞이지 않게 버린다(Warning·Verbose는 그대로 보임).
        $null = switch ($Module.Key) {
            '30_Memory' { Invoke-IRMemory -SkipMemory:([bool]$Precheck.SkipMemory) -TimeoutSeconds $MemoryTimeoutSeconds }
            '10_Volatile' { Invoke-IRVolatile -OutputPath $Context.OutputRoot }
            default { Invoke-IRModule -Context $Context }
        }
    }
    catch {
        # 모듈 안의 항목은 각자 상태를 남긴다. 여기 오는 것은 모듈 전체가 멈춘 경우(lib 누락, 진입 단계 오류 등).
        Write-IRModuleLog -Module $Module -Start $start -Status 'FAILED' -Reason ('{0}: module aborted: {1}' -f (Get-IRErrorCode -ErrorRecord $_), $_.Exception.Message)
    }
    Write-Verbose ('{0} 끝' -f $Module.Key)
}

# 1. 사전 점검(결과 루트를 만들기 전)
$precheck = Test-IRPrerequisite -OutputPath $OutputPath
foreach ($r in $precheck.Results) {
    if ($r.Passed) { Write-Verbose ('[precheck] {0}: {1}' -f $r.Check, $r.Detail) }
    else { Write-Warning ('[precheck] {0} ({1}): {2}' -f $r.Check, $r.Action, $r.Detail) }
}
$pathCheck = @($precheck.Results | Where-Object { $_.Check -eq 'output_path' }) | Select-Object -First 1
if (-not $pathCheck -or -not $pathCheck.Passed) {
    # 저장 경로를 쓸 수 없으면 로그도 남길 곳이 없다.
    Write-Error '저장 경로를 사용할 수 없어 수집을 시작하지 않습니다.'
    exit 1
}

# 2. 결과 루트·로그 생성, 사전 점검 기록
try {
    $ctx = New-IRContext -OutputPath ([IO.Path]::GetFullPath($OutputPath)) -CaseId $CaseId -RepoRoot $PSScriptRoot
}
catch {
    Write-Error ('결과 폴더를 만들 수 없습니다: {0}' -f $_.Exception.Message)
    exit 1
}
Write-IRPrecheckLog -Precheck $precheck

$stopped = -not $precheck.CanContinue
if ($stopped) {
    Write-Warning '사전 점검 중단 조건에 해당해 수집하지 않습니다. 사유는 80_report\collection_log.csv를 확인하세요.'
}
else {
    # 3. 모듈 실행(발주처 Q10 순서)
    foreach ($module in $script:ModulePlan) {
        Invoke-IRModuleFile -Module $module -Context $ctx -Precheck $precheck -MemoryTimeoutSeconds $MemoryTimeoutSeconds
    }
}

# 4. 결과 파일 SHA-256 목록(맨 마지막. 이후 결과 폴더에 쓰지 않는다)
$hash = Export-IRHashManifest
[pscustomobject]@{
    OutputRoot   = $ctx.OutputRoot
    Stopped      = $stopped
    HashManifest = $hash.FullPath
    HashedFiles  = $hash.FileCount
    HashFailures = $hash.FailedCount
}
if ($stopped) { exit 1 }
exit 0
