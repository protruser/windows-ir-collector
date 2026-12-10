#Requires -Version 5.1
<#
    30_Memory.ps1
    FR-03 물리 메모리 이미지 수집 모듈 -> 30_memory\
    승인 도구(config\tools.json Role=MemoryAcquisition, WinPmem)를 Tools.psm1로 검증·실행하여
    30_memory\memory.raw와 30_memory\memory_meta.json을 생성하고,
    80_report\collection_log.csv 및 acquisition.csv에 결과를 기록한다.
    전제: 호출 전에 Log → Tools → Common → Precheck 순서로 lib 모듈을 로드하고 New-IRContext를 실행해야 한다.
#>

Set-StrictMode -Version 2.0

# 목적: 대상 시스템의 실제 물리 RAM 크기(바이트)를 조회한다.
# 입력: 없음. 출력: [long] 물리 메모리 크기(조회 실패 시 0).
function Get-IRPhysicalMemorySize {
    [CmdletBinding()]
    [OutputType([long])]
    param()
    try {
        $cs = Get-CimInstance -ClassName 'Win32_ComputerSystem' -ErrorAction Stop
        if ($null -ne $cs -and $null -ne $cs.TotalPhysicalMemory) {
            return [long]$cs.TotalPhysicalMemory
        }
    }
    catch {
        Write-Warning ('물리 메모리 크기 조회 실패: {0}' -f $_.Exception.Message)
    }
    return [long]0
}

# 목적: 메모리 이미지 저장 볼륨의 파일시스템(FAT32 4GB 제한)과 가용 공간을 점검한다.
#       raw 이미지는 주소 공간의 빈 구간까지 포함해 RAM보다 크므로 필요 공간은 RAM + 여유분으로 잡는다.
# 입력: 저장 폴더 전체 경로, 필요 공간(바이트, 0 이하면 점검 생략). 출력: {CanWrite, Reason}.
function Test-IRMemoryOutputVolume {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$OutputDir,
        [Parameter(Mandatory = $true)][long]$RequiredBytes
    )
    $result = [pscustomobject]@{ CanWrite = $true; Reason = '' }
    if ($RequiredBytes -le 0) { return $result }

    try {
        $root = [IO.Path]::GetPathRoot($OutputDir)
        if ([string]::IsNullOrWhiteSpace($root) -or $root.StartsWith('\\')) {
            return $result
        }
        $drive = New-Object -TypeName 'System.IO.DriveInfo' -ArgumentList $root
        $fs = [string]$drive.DriveFormat
        $free = [long]$drive.AvailableFreeSpace

        if ($fs -ieq 'FAT32' -and $RequiredBytes -ge [long]4GB) {
            $result.CanWrite = $false
            $result.Reason = ('FAT32 파일시스템은 4GB 이상 메모리 이미지를 저장할 수 없습니다 (필요 {0:N1} GB, exFAT 또는 NTFS 필요).' -f ($RequiredBytes / 1GB))
            return $result
        }
        if ($free -lt $RequiredBytes) {
            $result.CanWrite = $false
            $result.Reason = ('저장 볼륨 가용 공간이 부족합니다 (가용 {0:N1} GB / 필요 {1:N1} GB = 물리 메모리 + 여유분).' -f ($free / 1GB), ($RequiredBytes / 1GB))
            return $result
        }
    }
    catch {
        Write-Warning ('저장 볼륨 정보 확인 실패: {0}' -f $_.Exception.Message)
    }
    return $result
}

# 목적: 생성된 메모리 이미지 파일의 크기(바이트)를 조회한다.
# 입력: 이미지 파일 전체 경로. 출력: [long] 파일 크기(파일 없음·조회 실패 시 0).
function Get-IRMemoryFileSize {
    [CmdletBinding()]
    [OutputType([long])]
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )
    try {
        $longPath = ConvertTo-IRLongPath -Path $Path
        $fi = New-Object -TypeName 'System.IO.FileInfo' -ArgumentList $longPath
        if ($fi.Exists) {
            return [long]$fi.Length
        }
    }
    catch {
        Write-Warning ('메모리 이미지 크기 조회 실패: {0} ({1})' -f $Path, $_.Exception.Message)
    }
    return [long]0
}

# 목적: WinPmem 출력의 메모리 구간 목록("Start 0x... - Length 0x...")에서 기대 이미지 크기를 구한다.
#       raw 이미지는 주소 0부터 마지막 구간 끝까지 채우므로 기대 크기 = 구간 끝 주소(Start+Length)의 최댓값.
# 입력: 도구 출력 문자열. 출력: [long] 기대 크기(구간 목록이 없으면 0).
function Get-IRMemoryExpectedSize {
    [CmdletBinding()]
    [OutputType([long])]
    param(
        [AllowEmptyString()][string]$ToolOutput = ''
    )
    $max = [long]0
    foreach ($m in [regex]::Matches($ToolOutput, 'Start 0x([0-9A-Fa-f]+) - Length 0x([0-9A-Fa-f]+)')) {
        $end = [Convert]::ToInt64($m.Groups[1].Value, 16) + [Convert]::ToInt64($m.Groups[2].Value, 16)
        if ($end -gt $max) { $max = $end }
    }
    return $max
}

# 목적: docs/output-structure.md 규격(9개 키)에 맞는 memory_meta.json 객체를 생성한다.
# 입력: 도구명·버전, 이미지 형식, 시작·종료 UTC 시각, 완료 여부, 파일명, 파일 크기, 물리 메모리 크기.
# 출력: PSCustomObject.
function ConvertTo-IRMemoryMeta {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$Tool = '',
        [AllowEmptyString()][string]$ToolVersion = '',
        [Parameter(Mandatory = $true)][string]$ImageFormat,
        [Parameter(Mandatory = $true)][string]$StartTime_UTC,
        [AllowEmptyString()][string]$EndTime_UTC = '',
        [Parameter(Mandatory = $true)][bool]$Completed,
        [Parameter(Mandatory = $true)][string]$OutputFile,
        [Parameter(Mandatory = $true)][long]$FileSizeBytes,
        [Parameter(Mandatory = $true)][long]$PhysicalMemoryBytes
    )
    return [pscustomobject][ordered]@{
        Tool                = $Tool
        ToolVersion         = $ToolVersion
        ImageFormat         = $ImageFormat
        StartTime_UTC       = $StartTime_UTC
        EndTime_UTC         = $EndTime_UTC
        Completed           = $Completed
        OutputFile          = $OutputFile
        FileSizeBytes       = $FileSizeBytes
        PhysicalMemoryBytes = $PhysicalMemoryBytes
    }
}

# 목적: FR-03 물리 메모리 이미지를 수집하고 memory_meta.json, collection_log, acquisition에 기록한다.
# 입력: -SkipMemory(사전 점검 가용 공간 부족 등으로 생략 시), -TimeoutSeconds(도구 실행 제한 시간, 기본 1800초).
# 출력: 없음(모든 결과는 결과 폴더와 로그에 기록).
function Invoke-IRMemory {
    [CmdletBinding()]
    param(
        [switch]$SkipMemory,
        [ValidateRange(0, 86400)][int]$TimeoutSeconds = 1800
    )

    $requiredCommands = @(
        'Get-IRContext',
        'New-IROutputDirectory',
        'Resolve-IROutputPath',
        'ConvertTo-IRLongPath',
        'Export-IRJson',
        'Get-IRUtcNow',
        'Invoke-IRCollectionItem',
        'Write-IRAcquisitionLog',
        'Get-IRTool',
        'Invoke-IRTool',
        'Get-IRMemoryRequiredByte'
    )
    foreach ($cmd in $requiredCommands) {
        if (-not (Get-Command -Name $cmd -ErrorAction SilentlyContinue)) {
            throw ("필수 lib 함수 '{0}'을 찾을 수 없습니다. Log → Tools → Common → Precheck 순서로 불러오세요." -f $cmd)
        }
    }

    # 컨텍스트 초기화 여부 확인(호출 실수 조기 감지)
    [void](Get-IRContext)

    Invoke-IRCollectionItem -ItemId 'FR-03' -ItemName 'physical_memory' -Source 'PhysicalMemory' -ScriptBlock {
        $imageFileName = 'memory.raw'
        $imageFormat = 'raw'
        $imageRelPath = '30_memory\memory.raw'
        $metaRelPath = '30_memory\memory_meta.json'
        $toolOutputRelPath = '30_memory\winpmem_output.json'
        $startTime = Get-IRUtcNow

        $memDir = New-IROutputDirectory -RelativePath '30_memory'
        if ($null -eq $memDir) {
            return @{
                Status      = 'FAILED'
                RecordCount = 0
                Reason      = '30_memory 폴더 생성 실패'
                OutputFile  = ''
            }
        }

        $ramBytes = Get-IRPhysicalMemorySize
        $tool = Get-IRTool -Role 'MemoryAcquisition'
        $toolName = [string]$tool.Name
        $toolVersion = [string]$tool.Version

        # 1) 사전 점검 가용 공간 부족 등으로 생략 지시된 경우
        if ($SkipMemory.IsPresent) {
            $endTime = Get-IRUtcNow
            $skipMeta = ConvertTo-IRMemoryMeta -Tool $toolName -ToolVersion $toolVersion -ImageFormat $imageFormat `
                -StartTime_UTC $startTime -EndTime_UTC $endTime -Completed $false `
                -OutputFile $imageFileName -FileSizeBytes 0 -PhysicalMemoryBytes $ramBytes
            [void](Export-IRJson -RelativePath $metaRelPath -InputObject $skipMeta)
            return @{
                Status      = 'FAILED'
                RecordCount = 0
                Reason      = '사전 점검 가용 공간 부족으로 메모리 수집 생략 (-SkipMemory)'
                OutputFile  = ''
            }
        }

        # 2) tools.json에 MemoryAcquisition 도구가 등록되지 않은 경우
        if (-not $tool.Registered) {
            $endTime = Get-IRUtcNow
            $unregMeta = ConvertTo-IRMemoryMeta -Tool '' -ToolVersion '' -ImageFormat $imageFormat `
                -StartTime_UTC $startTime -EndTime_UTC $endTime -Completed $false `
                -OutputFile $imageFileName -FileSizeBytes 0 -PhysicalMemoryBytes $ramBytes
            [void](Export-IRJson -RelativePath $metaRelPath -InputObject $unregMeta)
            return @{
                Status      = 'UNSUPPORTED'
                RecordCount = 0
                Reason      = 'tools.json에 MemoryAcquisition 승인 도구가 등록되지 않았습니다.'
                OutputFile  = ''
            }
        }

        # 3) 저장 볼륨 파일시스템(FAT32 4GB 제한) 및 가용 공간 점검
        # 필요 공간 = 물리 메모리 + 여유분. 사전 점검(Precheck.psm1)과 같은 함수로 계산한다.
        $requiredBytes = Get-IRMemoryRequiredByte -PhysicalMemoryBytes $ramBytes
        $volCheck = Test-IRMemoryOutputVolume -OutputDir $memDir -RequiredBytes $requiredBytes
        if (-not $volCheck.CanWrite) {
            $endTime = Get-IRUtcNow
            $volMeta = ConvertTo-IRMemoryMeta -Tool $toolName -ToolVersion $toolVersion -ImageFormat $imageFormat `
                -StartTime_UTC $startTime -EndTime_UTC $endTime -Completed $false `
                -OutputFile $imageFileName -FileSizeBytes 0 -PhysicalMemoryBytes $ramBytes
            [void](Export-IRJson -RelativePath $metaRelPath -InputObject $volMeta)
            return @{
                Status      = 'FAILED'
                RecordCount = 0
                Reason      = $volCheck.Reason
                OutputFile  = ''
            }
        }

        # 4) 기존 이미지 파일 덮어쓰기 방지
        $imageFullPath = Resolve-IROutputPath -RelativePath $imageRelPath
        if ([IO.File]::Exists((ConvertTo-IRLongPath -Path $imageFullPath))) {
            $endTime = Get-IRUtcNow
            $existingSize = Get-IRMemoryFileSize -Path $imageFullPath
            $existsMeta = ConvertTo-IRMemoryMeta -Tool $toolName -ToolVersion $toolVersion -ImageFormat $imageFormat `
                -StartTime_UTC $startTime -EndTime_UTC $endTime -Completed $false `
                -OutputFile $imageFileName -FileSizeBytes $existingSize -PhysicalMemoryBytes $ramBytes
            [void](Export-IRJson -RelativePath $metaRelPath -InputObject $existsMeta)
            return @{
                Status      = 'FAILED'
                RecordCount = 0
                Reason      = ('대상 이미지 파일이 이미 존재합니다: {0}' -f $imageFullPath)
                OutputFile  = ''
            }
        }

        # 5) 실행 전 초기 memory_meta.json 선기록(중간 강제 종료 시에도 Completed=false 유지)
        $initMeta = ConvertTo-IRMemoryMeta -Tool $toolName -ToolVersion $toolVersion -ImageFormat $imageFormat `
            -StartTime_UTC $startTime -EndTime_UTC '' -Completed $false `
            -OutputFile $imageFileName -FileSizeBytes 0 -PhysicalMemoryBytes $ramBytes
        if ($null -eq (Export-IRJson -RelativePath $metaRelPath -InputObject $initMeta)) {
            return @{
                Status      = 'FAILED'
                RecordCount = 0
                Reason      = '초기 memory_meta.json 저장 실패'
                OutputFile  = ''
            }
        }

        # 6) 승인 도구 해시 확인 및 실행(Tools.psm1 경유)
        $toolResult = Invoke-IRTool -Role 'MemoryAcquisition' -Parameters @{ Output = $imageFullPath } -TimeoutSeconds $TimeoutSeconds
        $toolStart = if (-not [string]::IsNullOrEmpty([string]$toolResult.StartTime_UTC)) { [string]$toolResult.StartTime_UTC } else { $startTime }
        $toolEnd = if (-not [string]::IsNullOrEmpty([string]$toolResult.EndTime_UTC)) { [string]$toolResult.EndTime_UTC } else { Get-IRUtcNow }
        $fileSize = Get-IRMemoryFileSize -Path $imageFullPath

        # 7) 도구 출력 전체 저장(판정 근거 보존). collection_log Reason에는 한 줄 요약만 남긴다.
        if ($toolResult.Executed) {
            $toolOutput = [pscustomobject][ordered]@{
                Tool          = $toolName
                ExitCode      = $toolResult.ExitCode
                TimedOut      = [bool]$toolResult.TimedOut
                StartTime_UTC = $toolStart
                EndTime_UTC   = $toolEnd
                StdOut        = [string]$toolResult.StdOut
                StdErr        = [string]$toolResult.StdErr
            }
            [void](Export-IRJson -RelativePath $toolOutputRelPath -InputObject $toolOutput)
        }

        # 8) 수집 결과 판정
        $status = 'FAILED'
        $completed = $false
        $recordCount = 0
        $reason = ''
        $outputFile = ''

        # 시간 초과면 도구 메시지(시간 초과 안내), 아니면 종료 코드를 Reason 앞머리로 쓴다.
        $exitText = if ($toolResult.TimedOut) { [string]$toolResult.Message } else { ('{0} exit={1}' -f $toolName, $toolResult.ExitCode) }

        if (-not $toolResult.Executed) {
            $status = if ($toolResult.ErrorCode -eq 'NotSupported') { 'UNSUPPORTED' } else { 'FAILED' }
            $reason = [string]$toolResult.Message
        }
        elseif ($fileSize -le 0) {
            $status = 'FAILED'
            $reason = ('{0}, 이미지 파일 미생성(백신 격리 또는 드라이버 로드 실패 가능, 출력: {1})' -f $exitText, $toolOutputRelPath)
        }
        else {
            $recordCount = 1
            $outputFile = $imageRelPath
            # 기대 크기: 도구가 보고한 메모리 구간의 끝 주소. 구간 목록을 못 읽으면 RAM 크기를 대체 기준으로 쓴다.
            $expectedBytes = Get-IRMemoryExpectedSize -ToolOutput ([string]$toolResult.StdOut + "`n" + [string]$toolResult.StdErr)
            $basis = 'memory ranges'
            if ($expectedBytes -le 0) {
                $expectedBytes = $ramBytes
                $basis = 'physical memory, 구간 목록 없음'
            }
            $sizeText = ('size {0:N0} / expected {1:N0} bytes ({2})' -f $fileSize, $expectedBytes, $basis)

            if ($toolResult.TimedOut) {
                $status = 'PARTIAL'
                $reason = ('{0}, 중단본, {1}' -f $exitText, $sizeText)
            }
            elseif ($toolResult.ExitCode -ne 0) {
                # exit≠0의 의미(성공 시 1 반환 여부)를 확인하기 전까지는 크기가 맞아도 미완료로 둔다.
                $status = 'PARTIAL'
                $reason = ('{0}, {1} (출력: {2})' -f $exitText, $sizeText, $toolOutputRelPath)
            }
            elseif ($expectedBytes -le 0 -or $fileSize -lt $expectedBytes) {
                $status = 'PARTIAL'
                $reason = ('이미지 크기 부족 또는 확인 불가: {0}' -f $sizeText)
            }
            else {
                $status = 'SUCCESS'
                $completed = $true
            }
        }

        # 9) 최종 memory_meta.json 저장
        $finalMeta = ConvertTo-IRMemoryMeta -Tool $toolName -ToolVersion $toolVersion -ImageFormat $imageFormat `
            -StartTime_UTC $toolStart -EndTime_UTC $toolEnd -Completed $completed `
            -OutputFile $imageFileName -FileSizeBytes $fileSize -PhysicalMemoryBytes $ramBytes
        if ($null -eq (Export-IRJson -RelativePath $metaRelPath -InputObject $finalMeta)) {
            if ($status -eq 'SUCCESS') {
                $status = 'PARTIAL'
                $reason = '메모리 이미지는 확보했으나 memory_meta.json 저장 실패'
            }
            else {
                $reason = if ($reason) { $reason + ' / memory_meta.json 저장 실패' } else { 'memory_meta.json 저장 실패' }
            }
        }

        # 10) 실제 이미지 파일이 생성된 경우에만 acquisition.csv 기록
        if ($fileSize -gt 0) {
            $acqStatus = if ($completed) { 'SUCCESS' } else { 'PARTIAL' }
            if (-not [string]::IsNullOrWhiteSpace([string]$tool.Method)) {
                Write-IRAcquisitionLog -ItemId 'FR-03' -SourcePath 'PhysicalMemory' -OriginalName '' `
                    -OutputFile $imageRelPath -Method ([string]$tool.Method) -Status $acqStatus -AcquiredTime_UTC $toolEnd
            }
            else {
                $warnMsg = 'tools.json에 Method가 비어 있어 acquisition.csv 기록을 생략했습니다.'
                Write-Warning $warnMsg
                $reason = if ($reason) { $reason + ' / ' + $warnMsg } else { $warnMsg }
            }
        }

        return @{
            Status      = $status
            RecordCount = $recordCount
            Reason      = $reason
            OutputFile  = $outputFile
        }
    }
}
