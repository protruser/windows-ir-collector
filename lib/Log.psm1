#Requires -Version 5.1
<#
    Log.psm1
    80_report\collection_log.csv, acquisition.csv 기록.
    다른 lib 모듈에 의존하지 않는다(Common.psm1이 이 모듈을 사용한다).
    시각 값은 호출하는 쪽이 'yyyy-MM-ddTHH:mm:ss.fffZ' 문자열로 넘긴다.
#>

Set-StrictMode -Version 2.0

$script:LogState = $null

$script:CollectionLogColumns = @('ItemId', 'ItemName', 'Source', 'StartTime_UTC', 'EndTime_UTC', 'Status', 'RecordCount', 'Reason', 'OutputFile')
$script:AcquisitionColumns = @('ItemId', 'SourcePath', 'OriginalName', 'OutputFile', 'Method', 'Status', 'AcquiredTime_UTC')
$script:BaseMethods = @('RawCopy', 'RegSave', 'FileCopy', 'WevtutilExport', 'Query')

# 목적: 값 하나를 CSV 칸 문자열로 만든다(항상 큰따옴표로 감싸고 내부 큰따옴표는 두 번 쓴다).
# 입력: 임의 값. 출력: "..." 문자열.
function ConvertTo-LogCsvField {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return '""' }
    $text = [Convert]::ToString($Value, [Globalization.CultureInfo]::InvariantCulture)
    return '"' + $text.Replace('"', '""') + '"'
}

# 목적: 값 배열을 CSV 한 줄(CRLF 포함)로 만든다.
# 입력: 값 배열. 출력: 문자열.
function ConvertTo-LogCsvLine {
    param([object[]]$Values)
    $fields = foreach ($v in $Values) { ConvertTo-LogCsvField -Value $v }
    return ($fields -join ',') + "`r`n"
}

# 목적: 로그 파일에 한 줄을 덧붙인다(BOM 없이 append. 파일 생성 시에만 BOM).
# 입력: 전체 경로, 줄 문자열. 출력: 성공 여부.
function Add-LogLine {
    param([string]$Path, [string]$Line)
    try {
        [IO.File]::AppendAllText($Path, $Line, (New-Object Text.UTF8Encoding $false))
        return $true
    }
    catch {
        Write-Warning ("로그 기록 실패: {0} ({1})" -f $Path, $_.Exception.Message)
        return $false
    }
}

# 목적: 상대 경로 값 검사(드라이브·UNC로 시작하면 안 된다).
# 입력: 경로 문자열. 출력: 없음. 잘못되면 예외(호출 실수).
function Assert-LogRelativePath {
    param([string]$Path, [string]$Name)
    if ([string]::IsNullOrEmpty($Path)) { return }
    if ([IO.Path]::IsPathRooted($Path)) {
        throw ("{0}는 결과 루트 기준 상대 경로여야 합니다: {1}" -f $Name, $Path)
    }
}

<#
.SYNOPSIS
    collection_log.csv, acquisition.csv를 열 제목만 넣어 만든다.
.PARAMETER OutputRoot
    결과 루트 전체 경로(<사건번호>_<PC명>_<시각>).
.PARAMETER ExtraMethods
    tools.json에 등록된 도구의 Method 값. 기본 5종에 더해 허용한다.
.OUTPUTS
    없음. 이미 파일이 있거나 만들 수 없으면 예외(시작 단계 오류).
#>
function Initialize-IRLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$OutputRoot,
        [string[]]$ExtraMethods = @()
    )
    if (-not [IO.Path]::IsPathRooted($OutputRoot)) {
        throw "OutputRoot는 전체 경로여야 합니다: $OutputRoot"
    }
    $reportDir = Join-Path $OutputRoot '80_report'
    $collectionPath = Join-Path $reportDir 'collection_log.csv'
    $acquisitionPath = Join-Path $reportDir 'acquisition.csv'

    if ((Test-Path -LiteralPath $collectionPath) -or (Test-Path -LiteralPath $acquisitionPath)) {
        throw "로그 파일이 이미 있습니다. 기존 결과에 덧쓰지 않습니다: $reportDir"
    }
    [void][IO.Directory]::CreateDirectory($reportDir)

    $bom = New-Object Text.UTF8Encoding $true
    [IO.File]::WriteAllText($collectionPath, (ConvertTo-LogCsvLine -Values $script:CollectionLogColumns), $bom)
    [IO.File]::WriteAllText($acquisitionPath, (ConvertTo-LogCsvLine -Values $script:AcquisitionColumns), $bom)

    $methods = @($script:BaseMethods) + @($ExtraMethods | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $script:LogState = [pscustomobject]@{
        OutputRoot      = $OutputRoot
        CollectionPath  = $collectionPath
        AcquisitionPath = $acquisitionPath
        Methods         = @($methods | Select-Object -Unique)
    }
}

<#
.SYNOPSIS
    collection_log.csv에 한 행을 덧붙인다.
.DESCRIPTION
    행 단위: 결과 파일(또는 폴더) 하나당 한 행. 사용자·브라우저·프로필별로 나뉘면 그 단위로 나눈다.
    잘못된 값(상태, 시각 형식, ItemId)은 예외(호출 실수). 파일 쓰기 실패는 Warning만 남긴다.
.OUTPUTS
    없음.
#>
function Write-IRCollectionLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidatePattern('^(FR|TR)-\d{2}$')][string]$ItemId,
        [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$ItemName,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Source,
        [Parameter(Mandatory = $true)][ValidatePattern('^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$')][string]$StartTime_UTC,
        [Parameter(Mandatory = $true)][ValidatePattern('^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$')][string]$EndTime_UTC,
        [Parameter(Mandatory = $true)][ValidateSet('SUCCESS', 'EMPTY', 'ABSENT', 'UNSUPPORTED', 'PARTIAL', 'FAILED')][string]$Status,
        [Parameter(Mandatory = $true)][ValidateRange(0, [long]::MaxValue)][long]$RecordCount,
        [AllowEmptyString()][string]$Reason = '',
        [AllowEmptyString()][string]$OutputFile = ''
    )
    if ($null -eq $script:LogState) { throw 'Initialize-IRLog를 먼저 호출하세요.' }
    Assert-LogRelativePath -Path $OutputFile -Name 'OutputFile'

    $line = ConvertTo-LogCsvLine -Values @($ItemId, $ItemName, $Source, $StartTime_UTC, $EndTime_UTC, $Status, $RecordCount, $Reason, $OutputFile)
    [void](Add-LogLine -Path $script:LogState.CollectionPath -Line $line)
}

<#
.SYNOPSIS
    acquisition.csv에 한 행을 덧붙인다. 실제로 복사·내보낸 파일만 기록한다.
.PARAMETER Method
    RawCopy, RegSave, FileCopy, WevtutilExport, Query 또는 tools.json에 등록된 도구의 Method.
.OUTPUTS
    없음.
#>
function Write-IRAcquisitionLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidatePattern('^(FR|TR)-\d{2}$')][string]$ItemId,
        [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$SourcePath,
        [AllowEmptyString()][string]$OriginalName = '',
        [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$OutputFile,
        [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Method,
        [Parameter(Mandatory = $true)][ValidateSet('SUCCESS', 'EMPTY', 'ABSENT', 'UNSUPPORTED', 'PARTIAL', 'FAILED')][string]$Status,
        [Parameter(Mandatory = $true)][ValidatePattern('^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$')][string]$AcquiredTime_UTC
    )
    if ($null -eq $script:LogState) { throw 'Initialize-IRLog를 먼저 호출하세요.' }
    if ($script:LogState.Methods -notcontains $Method) {
        throw ("허용되지 않은 Method: {0} (허용: {1})" -f $Method, ($script:LogState.Methods -join ', '))
    }
    Assert-LogRelativePath -Path $OutputFile -Name 'OutputFile'

    $line = ConvertTo-LogCsvLine -Values @($ItemId, $SourcePath, $OriginalName, $OutputFile, $Method, $Status, $AcquiredTime_UTC)
    [void](Add-LogLine -Path $script:LogState.AcquisitionPath -Line $line)
}

# 목적: 파일 하나의 SHA-256을 계산한다(공유 읽기, 긴 경로 가능).
# 입력: 전체 경로(\\?\ 접두사 가능). 출력: 대문자 16진수 문자열. 실패하면 예외.
function Get-LogFileSha256 {
    param([string]$Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    $fs = $null
    try {
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $fs = New-Object IO.FileStream ($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share, 1048576)
        $bytes = $sha.ComputeHash($fs)
        return ([BitConverter]::ToString($bytes) -replace '-', '')
    }
    finally {
        if ($fs) { $fs.Dispose() }
        $sha.Dispose()
    }
}

<#
.SYNOPSIS
    결과 루트 아래 모든 파일의 SHA-256 목록을 80_report\hashes.csv로 저장한다(증거 무결성 확인용).
.DESCRIPTION
    수집과 80_report 작성이 모두 끝난 뒤 맨 마지막에 한 번 호출한다. 이후에는 결과 폴더에 아무것도 쓰지 않는다
    (collection_log 포함). 그래서 이 단계의 결과는 collection_log에 남기지 않고, 파일별 실패는 hashes.csv의
    Error 열에 적는다. hashes.csv 자신은 목록에 넣지 않는다.
    열: RelativePath, SizeBytes, Sha256, HashedTime_UTC, Error. UTF-8 BOM, 모든 값 큰따옴표. 경로 순 정렬.
.OUTPUTS
    {FullPath, FileCount, FailedCount}. 목록 저장 자체가 실패하면 FullPath는 빈 값과 Warning. 예외 없음.
#>
function Export-IRHashManifest {
    [CmdletBinding()]
    param()
    $result = [pscustomobject]@{ FullPath = ''; FileCount = 0; FailedCount = 0 }
    if ($null -eq $script:LogState) { Write-Warning 'Initialize-IRLog를 먼저 호출하세요.'; return $result }

    $root = $script:LogState.OutputRoot.TrimEnd('\')
    $manifestPath = Join-Path (Join-Path $root '80_report') 'hashes.csv'
    # 260자를 넘는 결과 경로도 읽을 수 있게 \\?\ 접두사로 열거한다.
    $longRoot = if ($root.StartsWith('\\?\')) { $root } elseif ($root.StartsWith('\\')) { '\\?\UNC\' + $root.Substring(2) } else { '\\?\' + $root }
    $columns = @('RelativePath', 'SizeBytes', 'Sha256', 'HashedTime_UTC', 'Error')
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append((ConvertTo-LogCsvLine -Values $columns))

    $files = @()
    try {
        $files = @([IO.Directory]::EnumerateFiles($longRoot, '*', [IO.SearchOption]::AllDirectories) | Sort-Object)
    }
    catch {
        Write-Warning ("결과 파일 목록 조회 실패: {0} ({1})" -f $root, $_.Exception.Message)
    }

    foreach ($f in $files) {
        $rel = $f.Substring($longRoot.Length).TrimStart('\')
        if ($rel -ieq '80_report\hashes.csv') { continue }
        $size = ''; $hash = ''; $err = ''
        try {
            $size = (New-Object IO.FileInfo ($f)).Length
            $hash = Get-LogFileSha256 -Path $f
        }
        catch {
            $err = $_.Exception.Message
            $result.FailedCount++
        }
        $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fff', [Globalization.CultureInfo]::InvariantCulture) + 'Z'
        [void]$sb.Append((ConvertTo-LogCsvLine -Values @($rel, $size, $hash, $now, $err)))
        $result.FileCount++
    }

    try {
        [IO.File]::WriteAllText($manifestPath, $sb.ToString(), (New-Object Text.UTF8Encoding $true))
        $result.FullPath = $manifestPath
    }
    catch {
        Write-Warning ("hashes.csv 저장 실패: {0} ({1})" -f $manifestPath, $_.Exception.Message)
    }
    return $result
}

Export-ModuleMember -Function Initialize-IRLog, Write-IRCollectionLog, Write-IRAcquisitionLog, Export-IRHashManifest
