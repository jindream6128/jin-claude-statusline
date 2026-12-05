<#
.SYNOPSIS
    samples/ 의 stdin JSON 으로 statusline.ps1 을 실행해 세 모드 출력과 오류 대체 출력을 한 번에 확인한다.

.DESCRIPTION
    - 이 PC 에 있는 PowerShell 엔진(Windows PowerShell 5.1 / PowerShell 7)마다 같은 검사를 반복한다.
      없는 엔진은 "건너뜀"으로 표시한다.
    - 임시 폴더를 가짜 홈으로 쓴다(CLAUDE_SL_HOME). 실제 ~/.claude 와 ~/.claude.json 은 읽지도 쓰지도 않는다.
    - 날짜가 바뀌어도 결과가 같도록 현재 시각을 고정한다(CLAUDE_SL_NOW).
    - 검사가 하나라도 실패하면 exit 1, 모두 통과하면 exit 0.

    이 파일도 UTF-8 BOM + CRLF 로 저장하고, 이모지 / ESC 는 코드포인트로 만든다.

.PARAMETER ShowEscapes
    출력의 ESC 문자를 \e 로 바꿔 보여준다(색 / 굵게 시퀀스가 들어간 위치를 눈으로 볼 때).

.PARAMETER Keep
    끝나도 임시 폴더를 지우지 않는다(디버깅용).

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tests/run-samples.ps1
    pwsh -NoProfile -File tests/run-samples.ps1 -ShowEscapes
#>
[CmdletBinding()]
param(
    [switch]$ShowEscapes,
    [switch]$Keep
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# ============================================================================
# 공통 값
# ============================================================================

$AppName    = 'jin-claude-statusline'
$RepoRoot   = Split-Path -Parent $PSScriptRoot
$ScriptPath = Join-Path $RepoRoot 'statusline.ps1'
$ConfigPath = Join-Path $RepoRoot 'config.default.json'
$SampleDir  = Join-Path $RepoRoot 'samples'
$ThemeDir   = Join-Path $RepoRoot 'palettes'
$IsWin      = ($env:OS -eq 'Windows_NT')
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)
$Utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)    # 잘못된 바이트가 있으면 예외
$Esc        = [string][char]27
$BoldOn     = $Esc + '[1m'
$BoldOff    = $Esc + '[22m'
$ColorOff   = $Esc + '[39m'
$BackOff    = $Esc + '[49m'

# 기대값을 만들 때 쓰는 글리프. statusline.ps1 과 같은 코드포인트다.
$G = @{
    Folder   = [char]::ConvertFromUtf32(0x1F4C1)
    Branch   = [char]::ConvertFromUtf32(0x1F33F)
    Model    = [char]::ConvertFromUtf32(0x1F916)
    Email    = [char]::ConvertFromUtf32(0x1F464)
    Context  = [char]::ConvertFromUtf32(0x1F9E0)
    Usage5h  = [char]::ConvertFromUtf32(0x23F3)
    Usage7d  = [char]::ConvertFromUtf32(0x1F4C6)
    Cache    = [char]::ConvertFromUtf32(0x1F4BE)
    Duration = [char]::ConvertFromUtf32(0x1F552)
    Date     = [char]::ConvertFromUtf32(0x1F4C5)
    Fast     = [char]::ConvertFromUtf32(0x26A1)
    Session  = [char]::ConvertFromUtf32(0x1F4AC)
    Bar      = [char]::ConvertFromUtf32(0x2502)    # 구분자(세로선)
    BarBlock = [char]::ConvertFromUtf32(0x2586)    # 사용량 바의 칸 (기본 block 모양. 채운 칸과 빈 칸 모두 아래쪽 3/4 블록)
    BarFull  = [char]::ConvertFromUtf32(0x2588)    # 사용량 바의 꽉 찬 칸 (bar.style 이 smooth / round 일 때, bar.height 가 full 일 때)
    Bar58    = [char]::ConvertFromUtf32(0x2585)    # bar.height 5/8
    BarHalf  = [char]::ConvertFromUtf32(0x2584)    # bar.height 1/2
    BarLine  = [char]::ConvertFromUtf32(0x2501)    # bar.height line (굵은 가로선)
    CapLeft  = [char]::ConvertFromUtf32(0xE0B6)    # 사용량 바의 왼쪽 반원 마개 (bar.style 이 round 일 때)
    CapRight = [char]::ConvertFromUtf32(0xE0B4)    # 사용량 바의 오른쪽 반원 마개
    Warn     = [char]::ConvertFromUtf32(0x26A0)    # 컨텍스트 경고 '⚠ /compact'
    Reset    = [char]::ConvertFromUtf32(0x21BB)    # 리셋 시각 앞의 화살표 '↻ 14:30'
}
$Sep = ' ' + $G.Bar + ' '

# 하이라이트 모양(highlight.shape) -> @(왼쪽 마개, 오른쪽 마개). square 는 마개가 없다.
$HlCaps = @{
    'round'       = @($G.CapLeft, $G.CapRight)
    'slanted'     = @([char]::ConvertFromUtf32(0xE0BA), [char]::ConvertFromUtf32(0xE0BC))
    'pointed'     = @([char]::ConvertFromUtf32(0xE0B2), [char]::ConvertFromUtf32(0xE0B0))
    'round-plain' = @([char]::ConvertFromUtf32(0x25D6), [char]::ConvertFromUtf32(0x25D7))
}

# Catppuccin 공식 팔레트(v1.8.0)에서 이 프로젝트가 쓰는 색. https://catppuccin.com/palette
# palettes/*.json 의 값이 공식 값과 같은지, 그리고 출력의 색 시퀀스가 맞는지 볼 때 기준으로 쓴다.
$Palette = @{
    latte     = @{ green = '#40a02b'; yellow = '#df8e1d'; mauve = '#8839ef'; lavender = '#7287fd'; blue = '#1e66f5'; peach = '#fe640b'; red = '#d20f39'; overlay1 = '#8c8fa1'; surface2 = '#acb0be'; surface0 = '#ccd0da'; text = '#4c4f69'; base = '#eff1f5' }
    frappe    = @{ green = '#a6d189'; yellow = '#e5c890'; mauve = '#ca9ee6'; lavender = '#babbf1'; blue = '#8caaee'; peach = '#ef9f76'; red = '#e78284'; overlay1 = '#838ba7'; surface2 = '#626880'; surface0 = '#414559'; text = '#c6d0f5'; base = '#303446' }
    macchiato = @{ green = '#a6da95'; yellow = '#eed49f'; mauve = '#c6a0f6'; lavender = '#b7bdf8'; blue = '#8aadf4'; peach = '#f5a97f'; red = '#ed8796'; overlay1 = '#8087a2'; surface2 = '#5b6078'; surface0 = '#363a4f'; text = '#cad3f5'; base = '#24273a' }
    mocha     = @{ green = '#a6e3a1'; yellow = '#f9e2af'; mauve = '#cba6f7'; lavender = '#b4befe'; blue = '#89b4fa'; peach = '#fab387'; red = '#f38ba8'; overlay1 = '#7f849c'; surface2 = '#585b70'; surface0 = '#313244'; text = '#cdd6f4'; base = '#1e1e2e' }
}
# 역할 -> Catppuccin 색 이름 (docs/PLAN.md "요구사항 1: 테마" 의 역할 표)
# text / base 는 PLAN.md 표에 없고 하이라이트 때문에 더한 역할이다(tint-text 의 글자색 / solid 의 글자색과 tint 를 섞는 색).
$RoleColor = [ordered]@{
    folder = 'green'; branch = 'yellow'; model = 'mauve'; effort = 'lavender'
    contextOk = 'blue'; contextWarn = 'peach'; contextDanger = 'red'
    paceOk = 'green'; paceWarn = 'yellow'; paceDanger = 'red'
    muted = 'overlay1'; separator = 'surface2'; barEmpty = 'surface0'
    text = 'text'; base = 'base'
}
# palettes/<flavor>.json 의 barColors: 바의 "채운 부분"에만 쓰는 색. 여기에 없는 flavor / 역할은 역할 색과 같다.
# Latte 만 파스텔톤으로 정해 둔다(원색과 Latte 바탕색 base #eff1f5 를 55:45 로 섞은 색).
$BarColors = @{
    latte     = @{ contextOk = '#7ca5f5'; contextWarn = '#f7a374'; contextDanger = '#df758e'; paceOk = '#8fc486'; paceWarn = '#e6bb7e'; paceDanger = '#df758e' }
    frappe    = @{}
    macchiato = @{}
    mocha     = @{}
}
# 역할 -> 색 깊이 ansi16 일 때의 글자색 코드
$Ansi16 = @{
    folder = 32; branch = 33; model = 35; effort = 94
    contextOk = 34; contextWarn = 33; contextDanger = 31
    paceOk = 32; paceWarn = 33; paceDanger = 31
    muted = 90; separator = 90; barEmpty = 90
    base = 30
}

# 고정 시각: 2026-12-02 03:00:00 UTC (한국 시간으로 12/02 수요일 12:00)
$EpochStart = [DateTime]::new(1970, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
$NowUtc     = [DateTime]::new(2026, 12, 2, 3, 0, 0, [System.DateTimeKind]::Utc)
$NowEpoch   = [long](($NowUtc - $EpochStart).TotalSeconds)
$NowLocal   = $NowUtc.ToLocalTime()
$DayNames   = @('Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat')
$DateText   = ('{0:00}/{1:00} {2}' -f $NowLocal.Month, $NowLocal.Day, $DayNames[[int]$NowLocal.DayOfWeek])

# samples/normal.json 에 적힌 폴더와 세션 id. 테스트용 git 저장소 경로로 바꿔 끼울 때 쓴다.
$NormalDir     = 'C:\Users\user\projects\abc'
$NormalSession = 'sample-normal-0001'

# 가짜 홈에 넣는 ~/.claude.json.
# 실제 파일처럼 대소문자만 다른 키를 함께 넣어 둔다(ConvertFrom-Json 이 거부하는 형태).
$AccountJson = @'
{
  "numStartups": 12,
  "projects": {
    "c:/Users/user/projects/abc": { "lastCost": 0 },
    "C:/Users/user/projects/abc": { "lastCost": 0 }
  },
  "oauthAccount": {
    "accountUuid": "00000000-0000-0000-0000-000000000000",
    "emailAddress": "user@example.com",
    "organizationName": "Example Org"
  }
}
'@

$script:PassCount = 0
$script:FailCount = 0
$script:Failures  = New-Object System.Collections.Generic.List[string]
$script:EngineLabel = ''                                                # 지금 검사 중인 엔진 이름
$script:Context   = ''                                                  # 실패 목록에 붙일 "어느 엔진의 어느 검사인지"
$script:Timings   = New-Object System.Collections.Generic.List[long]    # 렌더러 실행 시간(ms)

# ============================================================================
# 검사 기록 / 출력
# ============================================================================

function Add-Check {
    # 검사 하나의 결과를 목록에 넣는다. 화면에는 Write-Checks 가 한꺼번에 찍는다.
    param($Checks, [bool]$Ok, [string]$Name, [string]$Detail = '')
    $Checks.Add([pscustomobject]@{ Ok = $Ok; Name = $Name; Detail = $Detail })
}

function Write-Checks {
    # 통과한 검사는 한 줄에 모아서, 실패한 검사는 하나씩 자세히 보여준다.
    param($Checks)
    $passed = @($Checks | Where-Object { $_.Ok })
    $failed = @($Checks | Where-Object { -not $_.Ok })
    $script:PassCount += $passed.Count
    $script:FailCount += $failed.Count
    if ($passed.Count -gt 0) {
        Write-Host ('      [PASS] ' + (@($passed | ForEach-Object { $_.Name }) -join ', '))
    }
    foreach ($item in $failed) {
        $script:Failures.Add($script:Context + ' :: ' + $item.Name)
        Write-Host ('      [FAIL] ' + $item.Name) -ForegroundColor Red
        if ($item.Detail.Length -gt 0) {
            foreach ($line in $item.Detail.Split("`n")) { Write-Host ('             ' + $line) -ForegroundColor Red }
        }
    }
}

function Write-Section {
    param([string]$Title)
    Write-Host ''
    Write-Host $Title -ForegroundColor Cyan
}

function Show-Run {
    # 렌더러가 실제로 출력한 내용을 그대로 보여준다.
    param([string]$Title, $Run)
    $script:Context = $script:EngineLabel + ' / ' + $Title
    Write-Host ('  --- ' + $Title + '  (exit ' + $Run.ExitCode + ', ' + $Run.Ms + ' ms)')
    $shown = $Run.Text.TrimEnd("`n")
    if ($ShowEscapes) { $shown = $shown.Replace($Esc, '\e') }
    foreach ($line in $shown.Split("`n")) { Write-Host ('      | ' + $line) }
}

# ============================================================================
# 프로세스 실행
# ============================================================================

function Invoke-Process {
    # 프로그램을 실행하면서 stdin 에 바이트를 그대로 넣고 stdout 을 바이트 그대로 받는다.
    # (PowerShell 파이프를 거치면 인코딩이 바뀌므로 Process 를 직접 쓴다.)
    param(
        [string]$Exe,
        [string]$Arguments,
        [byte[]]$InputBytes = [byte[]]::new(0),
        [hashtable]$Environment = @{},
        [string[]]$RemoveEnvironment = @()
    )
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $Exe
    $startInfo.Arguments = $Arguments
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    foreach ($name in $RemoveEnvironment) { [void]$startInfo.Environment.Remove($name) }
    foreach ($name in $Environment.Keys) { $startInfo.Environment[$name] = [string]$Environment[$name] }

    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $process = [System.Diagnostics.Process]::Start($startInfo)
    try {
        $stdout = New-Object System.IO.MemoryStream
        $copyTask = $process.StandardOutput.BaseStream.CopyToAsync($stdout)
        $stderrTask = $process.StandardError.ReadToEndAsync()
        try {
            # 문자 변환을 거치지 않도록 바탕 스트림에 바이트를 직접 쓴다.
            # (주의: .NET Framework 는 콘솔 입력 코드페이지가 65001 이면 Process.Start 시점에 stdin 맨 앞에
            #  UTF-8 BOM 을 넣는다. 그래서 "실행" 부분에서 [Console]::InputEncoding 을 BOM 없는 UTF-8 로 바꿔 둔다.)
            $stdin = $process.StandardInput.BaseStream
            if ($InputBytes.Length -gt 0) { $stdin.Write($InputBytes, 0, $InputBytes.Length) }
            $stdin.Flush()
            $stdin.Close()
        } catch {
            # 자식이 stdin 을 읽기 전에 끝난 경우. 결과는 exit code 와 출력으로 판단한다.
        }
        $finished = $process.WaitForExit(30000)
        if (-not $finished) { try { $process.Kill() } catch { } }
        [void]$copyTask.Wait(5000)
        [void]$stderrTask.Wait(5000)
        $watch.Stop()
        $exitCode = -1
        if ($finished) { $exitCode = $process.ExitCode }
        $stderr = ''
        if ($stderrTask.IsCompleted) { $stderr = [string]$stderrTask.Result }
        return [pscustomobject]@{
            TimedOut = (-not $finished)
            ExitCode = $exitCode
            Bytes    = $stdout.ToArray()
            Stderr   = $stderr
            Ms       = $watch.ElapsedMilliseconds
        }
    } finally {
        $process.Dispose()
    }
}

function Invoke-Renderer {
    # statusline.ps1 을 한 번 실행하고, 검사하기 쉬운 형태로 결과를 정리해 돌려준다.
    param(
        $Engine,
        [string]$HomeDir,
        [byte[]]$InputBytes = [byte[]]::new(0),
        [hashtable]$ExtraEnv = @{},
        [string]$ScriptFile = $ScriptPath,
        [switch]$KeepLog
    )
    $dataDir = Join-Path (Join-Path $HomeDir '.claude') $AppName
    $logPath = Join-Path $dataDir 'error.log'
    if (-not $KeepLog -and [System.IO.File]::Exists($logPath)) { [System.IO.File]::Delete($logPath) }

    # 기본 샘플(세션 sample-normal-0001)의 git 캐시를 매번 "방금 만든 것"으로 채워 둔다.
    # [2]~[5] 는 줄 배치 / 설정 / 색을 보는 검사라서, PC 가 바빠 git 이 2초를 넘겨도 결과가 흔들리지 않게 한다.
    # git 을 실제로 실행하는 경로는 [6] 에서 다른 세션 id 로 따로 검사한다.
    if ($HasGit) { [System.IO.File]::WriteAllLines($NormalCacheFile, [string[]]@($RepoDir, 'master'), $Utf8NoBom) }

    $environment = @{
        CLAUDE_SL_HOME          = $HomeDir     # 가짜 홈
        CLAUDE_SL_NOW           = $NowEpoch    # 고정 시각
        TEMP                    = $TmpDir      # git 캐시 파일이 임시 폴더 안에 생기게 한다
        TMP                     = $TmpDir
        TMPDIR                  = $TmpDir
        GIT_CEILING_DIRECTORIES = $Sandbox     # 임시 폴더 바깥의 git 저장소를 보지 않게 한다
    }
    foreach ($name in $ExtraEnv.Keys) { $environment[$name] = $ExtraEnv[$name] }

    $arguments = '-NoProfile -File "' + $ScriptFile + '"'
    if ($IsWin) { $arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $ScriptFile + '"' }

    # 이 터미널에 남아 있을 수 있는 설정용 환경변수는 지우고 실행한다.
    # COLUMNS(터미널 너비)도 지운다. 이 값이 있으면 렌더러가 좁은 터미널로 보고 항목을 빼서 결과가 흔들린다.
    # 이 셋을 쓰는 검사는 -ExtraEnv 로 직접 넣는다(지운 뒤에 넣으므로 그 값이 쓰인다).
    $run = Invoke-Process -Exe $Engine.Exe -Arguments $arguments -InputBytes $InputBytes -Environment $environment -RemoveEnvironment @('CLAUDE_SL_MODE', 'CLAUDE_SL_DUMP', 'COLUMNS')
    $script:Timings.Add($run.Ms)

    $bytes = $run.Bytes
    $validUtf8 = $true
    try { [void]$Utf8Strict.GetString($bytes) } catch { $validUtf8 = $false }
    $text = $Utf8NoBom.GetString($bytes)
    $plain = [regex]::Replace($text, [regex]::Escape($Esc) + '\[[0-9;]*m', '')   # ESC 시퀀스를 뺀 글자만
    $logLines = [string[]]@()
    if ([System.IO.File]::Exists($logPath)) { $logLines = [string[]][System.IO.File]::ReadAllLines($logPath, $Utf8NoBom) }

    return [pscustomobject]@{
        TimedOut  = $run.TimedOut
        ExitCode  = $run.ExitCode
        Ms        = $run.Ms
        Stderr    = $run.Stderr
        Text      = $text
        Plain     = $plain
        Lines     = [string[]]$plain.TrimEnd("`n").Split("`n")
        ValidUtf8 = $validUtf8
        HasBom    = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        HasCr     = $text.Contains("`r")
        LogLines  = $logLines
        DataDir   = $dataDir
    }
}

# ============================================================================
# 자주 쓰는 검사
# ============================================================================

function Add-BasicChecks {
    # 모든 실행에 공통인 약속: exit 0, 최소 한 줄, BOM / CR 없는 UTF-8
    param($Checks, $Run)
    Add-Check $Checks ((-not $Run.TimedOut) -and $Run.ExitCode -eq 0) 'exit 0' ('exit code = ' + $Run.ExitCode + ', 시간 초과 = ' + $Run.TimedOut + "`n" + $Run.Stderr)
    Add-Check $Checks ($Run.Plain.Trim().Length -gt 0) '최소 한 줄 출력'
    Add-Check $Checks ($Run.ValidUtf8 -and -not $Run.HasBom -and -not $Run.HasCr) 'UTF-8(BOM, CR 없음)' ('UTF-8 = ' + $Run.ValidUtf8 + ', BOM = ' + $Run.HasBom + ', CR = ' + $Run.HasCr)
}

function Add-OutputCheck {
    # ESC 시퀀스를 뺀 출력이 기대한 줄들과 정확히 같은지 본다.
    param($Checks, $Run, [string[]]$Expected, [string]$Name = '출력 일치')
    $actual = ($Run.Lines -join "`n")
    $wanted = ($Expected -join "`n")
    Add-Check $Checks ($actual -ceq $wanted) $Name ("기대:`n" + $wanted + "`n실제:`n" + $actual)
}

function Add-CleanLogCheck {
    # 정상 경로에서는 error.log 가 생기지 않고 stderr 도 비어 있어야 한다.
    param($Checks, $Run)
    $detail = (($Run.LogLines -join "`n") + "`n" + $Run.Stderr).Trim()
    Add-Check $Checks ($Run.LogLines.Count -eq 0 -and $Run.Stderr.Trim().Length -eq 0) '오류 로그 없음' $detail
}

function Add-LoggedCheck {
    # error.log 에 [$Source] 로 시작하는 기록이 남았는지 본다.
    # -Text 를 주면 그 글자가 들어 있는 기록인지까지 본다.
    param($Checks, $Run, [string]$Source, [string]$Text = '')
    $joined = ($Run.LogLines -join "`n")
    $name = 'error.log 에 [' + $Source + '] 기록'
    $found = $joined.Contains('[' + $Source + ']')
    if ($Text.Length -gt 0) {
        $name = 'error.log 에 [' + $Source + '] ' + $Text
        $found = (@($Run.LogLines | Where-Object { $_.Contains('[' + $Source + ']') -and $_.Contains($Text) }).Count -gt 0)
    }
    Add-Check $Checks $found $name ('error.log:' + "`n" + $joined)
}

# ============================================================================
# 색과 바의 기대값
# ============================================================================

function ConvertTo-FgSequence {
    # '#rrggbb' -> 그 색을 글자색으로 켜는 ESC 시퀀스(ESC[38;2;R;G;Bm)
    param([string]$Hex)
    $red   = [Convert]::ToInt32($Hex.Substring(1, 2), 16)
    $green = [Convert]::ToInt32($Hex.Substring(3, 2), 16)
    $blue  = [Convert]::ToInt32($Hex.Substring(5, 2), 16)
    return ($Esc + '[38;2;' + [string]$red + ';' + [string]$green + ';' + [string]$blue + 'm')
}

function Get-ColorOn {
    # 역할의 색을 켜는 ESC 시퀀스(기대값).
    #   truecolor : ESC[38;2;R;G;Bm  (flavor 의 공식 hex 에서 계산)
    #   ansi16    : ESC[<코드>m
    param([string]$Flavor, [string]$Role, [string]$Depth = 'truecolor')
    if ($Depth -eq 'ansi16') { return ($Esc + '[' + [string]$Ansi16[$Role] + 'm') }
    return (ConvertTo-FgSequence ([string]$Palette[$Flavor][$RoleColor[$Role]]))
}

function Get-BarColorOn {
    # 바의 "채운 부분" 색을 켜는 ESC 시퀀스(기대값).
    # $BarColors(테마 파일의 barColors)에 있으면 그 색, 없으면 역할 색과 같다. ansi16 은 항상 역할의 16색 코드.
    param([string]$Flavor, [string]$Role, [string]$Depth = 'truecolor')
    if ($Depth -eq 'ansi16' -or -not $BarColors[$Flavor].ContainsKey($Role)) { return (Get-ColorOn $Flavor $Role $Depth) }
    return (ConvertTo-FgSequence ([string]$BarColors[$Flavor][$Role]))
}

function Get-BackOn {
    # 역할의 색을 배경색으로 켜는 ESC 시퀀스(기대값). smooth / round 바의 트랙(barEmpty)에 쓰인다.
    #   truecolor : ESC[48;2;R;G;Bm
    #   ansi16    : ESC[<글자색 코드 + 10>m
    param([string]$Flavor, [string]$Role, [string]$Depth = 'truecolor')
    if ($Depth -eq 'ansi16') { return ($Esc + '[' + [string]([int]$Ansi16[$Role] + 10) + 'm') }
    return (Get-ColorOn $Flavor $Role).Replace('[38;2;', '[48;2;')
}

function Get-BarText {
    # 색 시퀀스를 뺀 block 바(기본 모양): 아래쪽 3/4 블록 $Width 개. bar.height 를 바꾼 검사는 -Glyph 로 그 높이의 글자를 준다.
    # 채운 칸과 빈 칸이 같은 글자라서, 색을 빼면 채운 양과 상관없이 모양이 같다.
    # 채운 칸 수는 색까지 비교하는 검사(Get-ExpectedMeter)가 본다.
    param([int]$Width = 10, [string]$Glyph = $G.BarBlock)
    return ($Glyph * $Width)
}

function Get-SmoothBarText {
    # 색 시퀀스를 뺀 smooth 바: 꽉 찬 블록 $Full 개 + 부분 블록 1개($Eighths/8 칸) + 남은 칸은 공백.
    # 칸 수는 검사마다 손으로 계산해서 넘긴다. 10칸 바는 1% 가 0.8/8칸이다.
    #   42% -> 33.6 -> 반올림 34 -> 4칸 + 2/8      12% -> 9.6 -> 10 -> 1칸 + 2/8      10% -> 8 -> 1칸
    param([int]$Full, [int]$Eighths = 0, [int]$Width = 10)
    $text = ([string]$G.BarFull * $Full)
    $used = $Full
    if ($Eighths -gt 0) {
        # 부분 블록: U+258F(1/8) ~ U+2589(7/8)
        $text += [char]::ConvertFromUtf32(0x2590 - $Eighths)
        $used++
    }
    return ($text + (' ' * ($Width - $used)))
}

function Get-RoundBarText {
    # 색 시퀀스를 뺀 round 바(bar.style 이 round 일 때): smooth 바의 양 끝에 반원 마개가 한 칸씩 붙는다.
    param([int]$Full, [int]$Eighths = 0, [int]$Width = 10)
    return ($G.CapLeft + (Get-SmoothBarText $Full $Eighths $Width) + $G.CapRight)
}

function Get-ExpectedMeter {
    # 색 시퀀스까지 포함한 block 바(기본 모양)의 "바 + %":
    #   <채운 부분 색>채운 칸<색 끔><barEmpty 색>빈 칸<색 끔> <역할 색>NN%<색 끔>
    # 채운 칸이 0 이면 빈 칸만, $Width 면 채운 칸만 나온다. 배경색은 쓰지 않는다.
    # 채운 칸 수는 검사마다 손으로 계산해서 넘긴다: 반올림(% / 10). 42% -> 4, 12% -> 1, 95% -> 10
    # 채운 부분 색은 barColors(Latte 는 파스텔), % 글자는 역할 색이다.
    # -Glyph : 칸 글자(bar.height 를 바꾼 검사용. 기본은 아래쪽 3/4 블록)
    param([string]$Flavor, [string]$Role, [int]$Percent, [int]$Filled, [string]$Depth = 'truecolor', [int]$Width = 10, [string]$Glyph = $G.BarBlock)
    $text = ''
    if ($Filled -gt 0) { $text += (Get-BarColorOn $Flavor $Role $Depth) + ($Glyph * $Filled) + $ColorOff }
    if ($Filled -lt $Width) { $text += (Get-ColorOn $Flavor 'barEmpty' $Depth) + ($Glyph * ($Width - $Filled)) + $ColorOff }
    return ($text + ' ' + (Get-ColorOn $Flavor $Role $Depth) + [string]$Percent + '%' + $ColorOff)
}

function Get-ExpectedSmoothMeter {
    # 색 시퀀스까지 포함한 smooth 바(10칸)의 "바 + %":
    #   <barEmpty 배경><채운 부분 색>바 글자<색 끔><배경 끔> <역할 색>NN%<색 끔>
    param([string]$Flavor, [string]$Role, [int]$Percent, [int]$Full, [int]$Eighths = 0)
    $bar = (Get-BackOn $Flavor 'barEmpty') + (Get-BarColorOn $Flavor $Role) + (Get-SmoothBarText $Full $Eighths) + $ColorOff + $BackOff
    return ($bar + ' ' + (Get-ColorOn $Flavor $Role) + [string]$Percent + '%' + $ColorOff)
}

function Get-ExpectedRoundMeter {
    # 색 시퀀스까지 포함한 round 바(10칸)의 "바 + %":
    #   <왼쪽 마개 색>마개<색 끔><barEmpty 배경><채운 부분 색>바 글자<색 끔><배경 끔><오른쪽 마개 색>마개<색 끔> <역할 색>NN%<색 끔>
    # 마개 색: 왼쪽은 조금이라도 찼으면 채운 부분 색, 오른쪽은 10칸이 다 찼을 때만 채운 부분 색. 그 밖에는 barEmpty(트랙) 색.
    param([string]$Flavor, [string]$Role, [int]$Percent, [int]$Full, [int]$Eighths = 0)
    $fill = Get-BarColorOn $Flavor $Role
    $track = Get-ColorOn $Flavor 'barEmpty'
    $left = $track
    if (($Full + $Eighths) -gt 0) { $left = $fill }
    $right = $track
    if ($Full -ge 10) { $right = $fill }
    $bar = $left + $G.CapLeft + $ColorOff
    $bar += (Get-BackOn $Flavor 'barEmpty') + $fill + (Get-SmoothBarText $Full $Eighths) + $ColorOff + $BackOff
    $bar += $right + $G.CapRight + $ColorOff
    return ($bar + ' ' + (Get-ColorOn $Flavor $Role) + [string]$Percent + '%' + $ColorOff)
}

function Get-ExpectedNormalDefault {
    # samples/normal.json 을 Default 모드로 그렸을 때의 출력 전체(색과 굵게 시퀀스 포함).
    # 고정 시각 기준으로 5시간 창은 50%, 7일 창은 73% 가 지났고 사용률은 12% / 10% 라서 둘 다 paceOk 다.
    param([string]$Flavor, [string]$Depth = 'truecolor')
    $sep = ' ' + (Get-ColorOn $Flavor 'separator' $Depth) + $G.Bar + $ColorOff + ' '

    $top = $G.Folder + ' ' + (Get-ColorOn $Flavor 'folder' $Depth) + $BoldOn + 'abc' + $BoldOff + $ColorOff
    if ($HasGit) { $top += $sep + $G.Branch + ' ' + (Get-ColorOn $Flavor 'branch' $Depth) + $BoldOn + 'master' + $BoldOff + $ColorOff }
    $top += $sep + $G.Model + ' ' + (Get-ColorOn $Flavor 'model' $Depth) + 'Opus 5.5' + $ColorOff
    $top += ' ' + (Get-ColorOn $Flavor 'effort' $Depth) + 'high' + $ColorOff
    $top += ' ' + (Get-ColorOn $Flavor 'effort' $Depth) + $G.Fast + $ColorOff
    $top += $sep + $G.Email + ' ' + (Get-ColorOn $Flavor 'muted' $Depth) + $BoldOn + 'user@example.com' + $BoldOff + $ColorOff

    $bottom = $G.Context + ' Context ' + (Get-ExpectedMeter $Flavor 'contextOk' 42 4 $Depth)
    $bottom += $sep + $G.Usage5h + ' 5h ' + (Get-ExpectedMeter $Flavor 'paceOk' 12 1 $Depth)
    $bottom += $sep + $G.Usage7d + ' 7d ' + (Get-ExpectedMeter $Flavor 'paceOk' 10 1 $Depth)

    return ($top + "`n" + $bottom + "`n")
}

function Get-ResetText {
    # 리셋 시각 항목(기대값): '↻ 14:30' / -WithDay 면 '↻ Fri 09:00'. resets_at(Unix 초)을 이 PC 의 현지 시각으로 바꾼다.
    # samples/normal.json 의 값은 한국 시간으로 5시간 창 14:30, 7일 창 Fri 09:00 이다(PLAN.md 미리보기와 같다).
    param([long]$Epoch, [switch]$WithDay)
    $local = $EpochStart.AddSeconds($Epoch).ToLocalTime()
    $text = ('{0:00}:{1:00}' -f $local.Hour, $local.Minute)
    if ($WithDay) { $text = $DayNames[[int]$local.DayOfWeek] + ' ' + $text }
    return ($G.Reset + ' ' + $text)
}

function Get-TintHex {
    # 하이라이트 tint / tint-text 의 배경색(기대값): 역할 색 22% + base 78%.
    # 채널마다 정수로 계산해 반올림한다(0.5 는 올림). statusline.ps1 의 Get-MixedColor 와 같은 계산이다.
    param([string]$Flavor, [string]$Role)
    $first = [string]$Palette[$Flavor][$RoleColor[$Role]]
    $second = [string]$Palette[$Flavor]['base']
    $hex = '#'
    foreach ($offset in @(1, 3, 5)) {
        $a = [Convert]::ToInt32($first.Substring($offset, 2), 16)
        $b = [Convert]::ToInt32($second.Substring($offset, 2), 16)
        $hex += '{0:x2}' -f [int][math]::Floor((($a * 22) + ($b * 78) + 50) / 100)
    }
    return $hex
}

function Get-HighlightColors {
    # 하이라이트 하나의 색 시퀀스(기대값): @{ Back = 배경색 켜기; Cap = 마개 글자색 켜기; Text = 항목 글자색 켜기 }
    #   solid     : 배경 = 역할 색, 글자 = base
    #   tint      : 배경 = tint,    글자 = 역할 색
    #   tint-text : 배경 = tint,    글자 = text
    #   마개는 배경과 같은 색을 글자색으로 쓴다.
    #   ansi16 은 모양과 상관없이 solid 와 같다(배경 = 역할의 16색 코드 + 10, 글자 = base 의 코드 30).
    param([string]$Flavor, [string]$Role, [string]$Style, [string]$Depth = 'truecolor')
    if ($Depth -eq 'ansi16') {
        return @{
            Back = $Esc + '[' + [string]([int]$Ansi16[$Role] + 10) + 'm'
            Cap  = $Esc + '[' + [string]$Ansi16[$Role] + 'm'
            Text = $Esc + '[' + [string]$Ansi16['base'] + 'm'
        }
    }
    $backHex = [string]$Palette[$Flavor][$RoleColor[$Role]]
    $textHex = [string]$Palette[$Flavor]['base']
    if ($Style -eq 'tint') {
        $textHex = $backHex
        $backHex = Get-TintHex $Flavor $Role
    } elseif ($Style -eq 'tint-text') {
        $textHex = [string]$Palette[$Flavor]['text']
        $backHex = Get-TintHex $Flavor $Role
    }
    $cap = ConvertTo-FgSequence $backHex
    return @{ Back = $cap.Replace('[38;2;', '[48;2;'); Cap = $cap; Text = (ConvertTo-FgSequence $textHex) }
}

function Get-ExpectedHighlight {
    # 하이라이트를 입힌 항목 하나(기대값). $Icon 이 비면 아이콘을 끈 경우다.
    #   square : <배경>(공백)<아이콘(공백)><글자색>글자<색 끔>(공백)<배경 끔>
    #   그 밖  : <마개색>왼쪽 마개<색 끔><배경><아이콘(공백)><글자색>글자<색 끔><배경 끔><마개색>오른쪽 마개<색 끔>
    param([string]$Flavor, [string]$Role, [string]$Style, [string]$Shape, [string]$Icon, [string]$Text, [switch]$Bold, [string]$Depth = 'truecolor')
    $c = Get-HighlightColors $Flavor $Role $Style $Depth
    $body = $Text
    if ($Bold) { $body = $BoldOn + $Text + $BoldOff }
    $inner = $c.Text + $body + $ColorOff
    if ($Icon.Length -gt 0) { $inner = $Icon + ' ' + $inner }
    if ($Shape -eq 'square') { return ($c.Back + ' ' + $inner + ' ' + $BackOff) }
    $caps = $HlCaps[$Shape]
    return ($c.Cap + $caps[0] + $ColorOff + $c.Back + $inner + $BackOff + $c.Cap + $caps[1] + $ColorOff)
}

function Get-ExpectedHighlightNormal {
    # samples/normal.json 을 하이라이트를 켜고 Default 모드로 그린 출력 전체(색 시퀀스 포함, 기대값).
    # 윗줄의 폴더 / 브랜치 / 모델 / 계정에만 하이라이트가 붙는다. effort 와 fast 는 하이라이트 밖이다.
    # 아랫줄(바)은 하이라이트와 상관없으므로 Get-ExpectedNormalDefault 의 아랫줄을 그대로 쓴다.
    param([string]$Flavor, [string]$Style, [string]$Shape, [string]$Depth = 'truecolor')
    $sep = ' ' + (Get-ColorOn $Flavor 'separator' $Depth) + $G.Bar + $ColorOff + ' '
    $top = Get-ExpectedHighlight $Flavor 'folder' $Style $Shape $G.Folder 'abc' -Bold -Depth $Depth
    if ($HasGit) { $top += $sep + (Get-ExpectedHighlight $Flavor 'branch' $Style $Shape $G.Branch 'master' -Bold -Depth $Depth) }
    $top += $sep + (Get-ExpectedHighlight $Flavor 'model' $Style $Shape $G.Model 'Opus 5.5' -Depth $Depth)
    $top += ' ' + (Get-ColorOn $Flavor 'effort' $Depth) + 'high' + $ColorOff
    $top += ' ' + (Get-ColorOn $Flavor 'effort' $Depth) + $G.Fast + $ColorOff
    $top += $sep + (Get-ExpectedHighlight $Flavor 'muted' $Style $Shape $G.Email 'user@example.com' -Bold -Depth $Depth)
    $bottom = (Get-ExpectedNormalDefault $Flavor $Depth).Split("`n")[1]
    return ($top + "`n" + $bottom + "`n")
}

function Get-PlainHighlight {
    # 색 시퀀스를 뺀 하이라이트 항목: square 는 양옆에 공백 한 칸, 그 밖은 양 끝에 마개.
    param([string]$Shape, [string]$Inner)
    if ($Shape -eq 'square') { return (' ' + $Inner + ' ') }
    return ($HlCaps[$Shape][0] + $Inner + $HlCaps[$Shape][1])
}

function Add-ExactCheck {
    # 출력이 ESC 시퀀스까지 기대값과 한 글자도 다르지 않은지 본다(Add-OutputCheck 는 ESC 를 빼고 비교한다).
    param($Checks, $Run, [string]$Expected, [string]$Name)
    $detail = "기대:`n" + $Expected.Replace($Esc, '\e') + "실제:`n" + $Run.Text.Replace($Esc, '\e')
    Add-Check $Checks ($Run.Text -ceq $Expected) $Name $detail
}

function Add-ColorCheck {
    # samples/normal.json 의 Default 출력이 그 flavor / 색 깊이의 색 시퀀스와 정확히 같은지 본다.
    param($Checks, $Run, [string]$Flavor, [string]$Depth = 'truecolor')
    Add-ExactCheck $Checks $Run (Get-ExpectedNormalDefault $Flavor $Depth) ('색 시퀀스 일치(' + $Flavor + ', ' + $Depth + ')')
}

# ============================================================================
# 테스트 재료 (가짜 홈, 샘플 입력, git 저장소)
# ============================================================================

function New-TestHome {
    # 가짜 홈 폴더를 만든다.
    #   -Settings <글자>       : 개인 설정 파일(.claude/jin-claude-statusline.json)의 내용. 생략하면 파일을 만들지 않는다.
    #   -SettingsWithBom       : 개인 설정을 BOM 붙은 UTF-8 로 저장한다(메모장 / PowerShell 5.1 로 저장한 경우).
    #   -NoAccount             : ~/.claude.json 을 만들지 않는다(로그인 정보 없음).
    #   -ClaudeSettings <글자> : Claude Code 자체의 설정 파일(.claude/settings.json)의 내용. theme auto 판별에 쓰인다.
    #   -AccountTheme <값>     : ~/.claude.json 에 "theme" 값을 넣는다(예전 버전 Claude Code 가 저장하던 위치).
    param([string]$Name, [string]$Settings, [switch]$SettingsWithBom, [switch]$NoAccount, [string]$ClaudeSettings, [string]$AccountTheme)
    $dir = Join-Path $Sandbox ('home-' + $Name)
    $claudeDir = Join-Path $dir '.claude'
    [void][System.IO.Directory]::CreateDirectory($claudeDir)
    if (-not $NoAccount) {
        $account = $AccountJson
        if ($PSBoundParameters.ContainsKey('AccountTheme')) {
            $account = $account.Replace('"numStartups": 12,', '"numStartups": 12, "theme": "' + $AccountTheme + '",')
        }
        [System.IO.File]::WriteAllText((Join-Path $dir '.claude.json'), $account, $Utf8NoBom)
    }
    if ($PSBoundParameters.ContainsKey('Settings')) {
        $encoding = $Utf8NoBom
        if ($SettingsWithBom) { $encoding = New-Object System.Text.UTF8Encoding($true) }
        [System.IO.File]::WriteAllText((Join-Path $claudeDir ($AppName + '.json')), $Settings, $encoding)
    }
    if ($PSBoundParameters.ContainsKey('ClaudeSettings')) {
        [System.IO.File]::WriteAllText((Join-Path $claudeDir 'settings.json'), $ClaudeSettings, $Utf8NoBom)
    }
    return $dir
}

function Get-SampleBytes {
    # 샘플 파일을 바이트 그대로 읽는다. (쉼표 연산자: 빈 배열도 배열로 돌려주기 위해)
    param([string]$Name)
    return ,([System.IO.File]::ReadAllBytes((Join-Path $SampleDir $Name)))
}

function Get-NormalInput {
    # samples/normal.json 의 폴더(와 세션 id)를 바꾼 입력을 만든다.
    param([string]$Dir, [string]$Session = $NormalSession)
    $text = $Utf8NoBom.GetString((Get-SampleBytes 'normal.json'))
    $old = $NormalDir.Replace('\', '\\')     # JSON 안에서는 \ 가 \\ 로 적혀 있다
    if (-not $text.Contains($old)) { throw 'samples/normal.json 의 폴더가 이 스크립트의 $NormalDir 과 다릅니다.' }
    $text = $text.Replace($old, $Dir.Replace('\', '\\')).Replace($NormalSession, $Session)
    return ,($Utf8NoBom.GetBytes($text))
}

function Get-UsageInput {
    # samples/normal.json 에서 컨텍스트 / 5시간 / 7일 사용률과 리셋 시각을 바꾼 입력을 만든다(색 검사용).
    #   -FiveHourReset / -SevenDayReset : 고정 시각에서 몇 초 뒤에 리셋되는지. $null 이면 resets_at 을 아예 뺀다.
    param([int]$Context, [int]$FiveHour, $FiveHourReset, [int]$SevenDay, $SevenDayReset)
    $window = {
        param([int]$percent, $resetAfter)
        if ($null -eq $resetAfter) { return ('"used_percentage": ' + [string]$percent) }
        return ('"used_percentage": ' + [string]$percent + ', "resets_at": ' + [string]($NowEpoch + [long]$resetAfter))
    }
    # @(찾을 정규식, 바꿀 글자). 샘플에 적힌 값(42 / 12 / 10 과 두 리셋 시각)을 기준으로 찾는다.
    $replacements = @(
        @('"used_percentage":\s*42', ('"used_percentage": ' + [string]$Context)),
        @('"used_percentage":\s*12,\s*"resets_at":\s*1796189400', (& $window $FiveHour $FiveHourReset)),
        @('"used_percentage":\s*10,\s*"resets_at":\s*1796342400', (& $window $SevenDay $SevenDayReset))
    )
    $text = $Utf8NoBom.GetString((Get-NormalInput $RepoDir))
    foreach ($pair in $replacements) {
        if (-not [regex]::IsMatch($text, $pair[0])) { throw ('samples/normal.json 에서 찾지 못했습니다: ' + $pair[0]) }
        $text = [regex]::Replace($text, $pair[0], $pair[1])
    }
    return ,($Utf8NoBom.GetBytes($text))
}

function Invoke-Git {
    # 테스트용 저장소를 만들 때 쓰는 git 실행. 실패하면 예외를 던진다.
    param([string]$Dir, [string[]]$GitArgs)
    $output = & git -C $Dir @GitArgs
    if ($LASTEXITCODE -ne 0) { throw ('git ' + ($GitArgs -join ' ') + ' 실패 (exit ' + $LASTEXITCODE + ')') }
    return [string]($output | Select-Object -First 1)
}

function New-GitRepo {
    # 테스트용 git 저장소를 만든다. -Commit 이면 빈 커밋을 하나 넣는다.
    # 'git commit' 대신 저수준 명령(write-tree / commit-tree)을 쓰는 이유:
    # 이 PC 의 전역 git 설정(서명, 훅, 사용자 이름)에 영향을 받지 않게 하기 위해서다.
    param([string]$Dir, [string]$Branch, [switch]$Commit)
    [void][System.IO.Directory]::CreateDirectory($Dir)
    [void](Invoke-Git $Dir @('init', '-q'))
    [void](Invoke-Git $Dir @('symbolic-ref', 'HEAD', ('refs/heads/' + $Branch)))
    if ($Commit) {
        $tree = (Invoke-Git $Dir @('write-tree')).Trim()
        $commitId = (Invoke-Git $Dir @('-c', 'user.name=jcs-test', '-c', 'user.email=jcs-test@example.com', 'commit-tree', $tree, '-m', 'init')).Trim()
        [void](Invoke-Git $Dir @('update-ref', ('refs/heads/' + $Branch), $commitId))
    }
}

# ============================================================================
# [1] 파일 형식 검사 (엔진과 무관하게 한 번)
# ============================================================================

function Test-ScriptFile {
    # *.ps1 파일이 약속한 형식인지 본다.
    #   UTF-8 BOM / CRLF / ESC 를 직접 쓰지 않음 / 문법 오류 없음 / 주석 밖에는 ASCII 만
    #   (-AllowHangul: 이 테스트 스크립트처럼 화면에 한글 안내를 찍는 파일은 한글까지 허용)
    param([string]$Path, [string]$Label, [switch]$AllowHangul)
    $script:Context = '파일 형식 / ' + $Label
    $checks = New-Object System.Collections.Generic.List[object]
    $bytes = [System.IO.File]::ReadAllBytes($Path)

    Add-Check $checks ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) 'UTF-8 BOM'

    $bareLf = 0; $bareCr = 0; $rawEsc = 0
    for ($i = 0; $i -lt $bytes.Length; $i++) {
        $b = $bytes[$i]
        if ($b -eq 10 -and ($i -eq 0 -or $bytes[$i - 1] -ne 13)) { $bareLf++ }
        if ($b -eq 13 -and ($i -eq $bytes.Length - 1 -or $bytes[$i + 1] -ne 10)) { $bareCr++ }
        if ($b -eq 27) { $rawEsc++ }
    }
    Add-Check $checks ($bareLf -eq 0 -and $bareCr -eq 0) 'CRLF' ('LF 만 있는 줄 = ' + $bareLf + ', CR 만 있는 줄 = ' + $bareCr)
    Add-Check $checks ($rawEsc -eq 0) 'ESC 직접 사용 없음' ('ESC 바이트 = ' + $rawEsc)

    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    $errorText = (@($errors) | ForEach-Object { 'line ' + $_.Extent.StartLineNumber + ': ' + $_.Message }) -join "`n"
    Add-Check $checks (@($errors).Count -eq 0) '문법 오류 없음' $errorText

    $bad = New-Object System.Collections.Generic.List[string]
    foreach ($token in $tokens) {
        if ($token.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment) { continue }
        foreach ($ch in $token.Text.ToCharArray()) {
            $code = [int]$ch
            if ($code -le 127) { continue }
            $isHangul = (($code -ge 0xAC00 -and $code -le 0xD7A3) -or ($code -ge 0x3131 -and $code -le 0x318E))
            if ($AllowHangul -and $isHangul) { continue }
            $bad.Add('line ' + $token.Extent.StartLineNumber + ': U+' + ('{0:X4}' -f $code))
            break
        }
    }
    $rule = '코드에 ASCII 만 사용'
    if ($AllowHangul) { $rule = '코드에 ASCII 와 한글만 사용' }
    Add-Check $checks ($bad.Count -eq 0) $rule ($bad -join "`n")

    Write-Host ('  --- ' + $Label)
    Write-Checks $checks
}

function Test-DataFiles {
    # 설정 파일과 샘플이 의도한 상태인지 본다(정상 샘플은 파싱되고, 깨진 샘플은 정말 깨져 있어야 한다).
    $script:Context = '파일 형식 / JSON'
    $checks = New-Object System.Collections.Generic.List[object]
    foreach ($path in @($ConfigPath, (Join-Path $SampleDir 'normal.json'), (Join-Path $SampleDir 'no-rate-limits.json'), (Join-Path $SampleDir 'before-first-response.json'))) {
        $ok = $true
        $message = ''
        try { [void](ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($path, $Utf8NoBom))) } catch { $ok = $false; $message = [string]$_.Exception.Message }
        Add-Check $checks $ok ((Split-Path -Leaf $path) + ' 파싱 가능') $message
    }
    $brokenIsBroken = $false
    try { [void](ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText((Join-Path $SampleDir 'broken.json'), $Utf8NoBom))) } catch { $brokenIsBroken = $true }
    Add-Check $checks $brokenIsBroken 'broken.json 은 깨진 JSON'
    Add-Check $checks ((Get-SampleBytes 'empty.json').Length -eq 0) 'empty.json 은 0바이트'
    Write-Host '  --- config.default.json, samples/*.json'
    Write-Checks $checks
}

function Test-PluginFiles {
    # 플러그인 파일: 매니페스트 두 개가 파싱되고 이름이 서로 맞는지, 버전이 semver 인지, skill 4개가 있는지 본다.
    # (형식 전체는 'claude plugin validate .' 가 본다. 여기서는 그 명령이 없는 PC 에서도 기본만 확인한다.)
    $script:Context = '파일 형식 / 플러그인'
    $checks = New-Object System.Collections.Generic.List[object]
    $pluginDir = Join-Path $RepoRoot '.claude-plugin'
    $marketplace = $null
    $plugin = $null
    try { $marketplace = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText((Join-Path $pluginDir 'marketplace.json'), $Utf8NoBom)) } catch { }
    try { $plugin = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText((Join-Path $pluginDir 'plugin.json'), $Utf8NoBom)) } catch { }
    Add-Check $checks ($null -ne $marketplace -and $null -ne $plugin) 'marketplace.json / plugin.json 파싱 가능'
    if ($null -ne $marketplace -and $null -ne $plugin) {
        $entry = @($marketplace.plugins)[0]
        Add-Check $checks ($marketplace.name -eq $AppName -and $entry.name -eq $AppName -and $plugin.name -eq $AppName -and $entry.source -eq './') ('이름이 모두 ' + $AppName + ', source "./"')
        Add-Check $checks ([string]$plugin.version -match '^\d+\.\d+\.\d+$') ('plugin.json version 이 semver (' + [string]$plugin.version + ')')
    }
    $skillsOk = $true
    foreach ($name in @('setup', 'mode', 'theme', 'update', 'uninstall')) {
        $path = Join-Path (Join-Path (Join-Path $RepoRoot 'skills') $name) 'SKILL.md'
        if (-not [System.IO.File]::Exists($path)) { $skillsOk = $false; continue }
        $text = [System.IO.File]::ReadAllText($path, $Utf8NoBom)
        # frontmatter 의 name 이 폴더 이름과 같고, 설치 스크립트를 플러그인 경로 변수로 부르는지
        # (줄바꿈은 LF / CRLF 어느 쪽이든 받는다)
        if (-not ($text.StartsWith('---') -and [regex]::IsMatch($text, '(?m)^name: ' + $name + '\r?$') -and $text.Contains('${CLAUDE_PLUGIN_ROOT}/scripts/install.ps1'))) { $skillsOk = $false }
    }
    Add-Check $checks $skillsOk 'skills/setup, mode, theme, update, uninstall 의 SKILL.md (name, 설치 스크립트 경로)'
    Add-Check $checks (-not [System.IO.Directory]::Exists((Join-Path $RepoRoot 'themes'))) 'themes/ 폴더 없음 (Claude Code 가 플러그인의 UI 테마로 읽는 이름이라 palettes/ 를 쓴다)'
    Write-Host '  --- .claude-plugin, skills'
    Write-Checks $checks
}

function Test-ThemeFiles {
    # palettes/<flavor>.json 4개가 역할($RoleColor 의 15개)을 빠짐없이 갖고 있고, 색이 Catppuccin 공식 값과 같은지 본다.
    $script:Context = '파일 형식 / palettes'
    $checks = New-Object System.Collections.Generic.List[object]
    foreach ($flavor in @('latte', 'frappe', 'macchiato', 'mocha')) {
        $problems = New-Object System.Collections.Generic.List[string]
        try {
            $theme = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText((Join-Path $ThemeDir ($flavor + '.json')), $Utf8NoBom))
            $names = @($theme.colors.PSObject.Properties | ForEach-Object { $_.Name })
            foreach ($role in $RoleColor.Keys) {
                $wanted = [string]$Palette[$flavor][$RoleColor[$role]]
                $actual = '(없음)'
                if ($names -contains $role) { $actual = [string]$theme.colors.$role }
                if ($actual -cne $wanted) { $problems.Add($role + ' = ' + $actual + ' (공식 ' + $RoleColor[$role] + ' 은 ' + $wanted + ')') }
            }
            foreach ($name in $names) {
                if (-not $RoleColor.Contains($name)) { $problems.Add('모르는 역할: ' + $name) }
            }

            # barColors: 이 스크립트의 $BarColors 와 정확히 같아야 한다(비어 있는 flavor 는 barColors 가 없어야 한다).
            $barNames = @()
            if (@($theme.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'barColors') {
                $barNames = @($theme.barColors.PSObject.Properties | ForEach-Object { $_.Name })
            }
            foreach ($role in $BarColors[$flavor].Keys) {
                $actual = '(없음)'
                if ($barNames -contains $role) { $actual = [string]$theme.barColors.$role }
                if ($actual -cne [string]$BarColors[$flavor][$role]) { $problems.Add('barColors.' + $role + ' = ' + $actual + ' (기대 ' + $BarColors[$flavor][$role] + ')') }
            }
            foreach ($name in $barNames) {
                if (-not $BarColors[$flavor].ContainsKey($name)) { $problems.Add('기대하지 않은 barColors 역할: ' + $name) }
            }
        } catch {
            $problems.Add([string]$_.Exception.Message)
        }
        Add-Check $checks ($problems.Count -eq 0) ($flavor + '.json 역할 ' + [string]$RoleColor.Count + '개가 공식 색과 같음, barColors 일치') ($problems -join "`n")
    }
    Write-Host '  --- palettes/*.json'
    Write-Checks $checks
}

# ============================================================================
# [2]~[6] 엔진 하나에 대한 검사
# ============================================================================

function Test-Engine {
    param($Engine)
    # 변수 이름은 대소문자를 가리지 않는다. 여기서 $script:Engine 에 쓰면
    # 아래 "실행" 부분의 foreach ($engine in $engines) 변수를 덮어쓰게 되므로 다른 이름을 쓴다.
    $script:EngineLabel = $Engine.Label

    # 폴더 / 브랜치 부분은 git 이 있을 때만 브랜치가 붙는다.
    $branchCompact = ''
    $branchGroup = ''
    if ($HasGit) {
        $branchCompact = ' ' + $G.Branch + ' master'
        $branchGroup = $Sep + $G.Branch + ' master'
    }
    $normalInput = Get-NormalInput $RepoDir

    # 자주 쓰는 기대 줄 (ESC 시퀀스를 뺀 모양)
    #   - Default / Full 은 컨텍스트와 사용량에 10칸 block 바(아래쪽 3/4 블록)가 붙는다.
    #     채운 칸과 빈 칸이 같은 글자라 색을 빼면 모양이 같다. 채운 칸 수는 [2] 의 색 검사와 [5] 의 상태 색 검사가 본다.
    #   - Compact 는 바 없이 % 만 나오고(short), 모델은 첫 단어만, 컨텍스트는 'Context' 라벨 없이 아이콘과 % 만 나온다.
    #   - Full 은 컨텍스트 뒤에 토큰 수(84k/200k), 사용량 뒤에 리셋 시각(↻ 14:30 / ↻ Fri 09:00)이 붙는다.
    $normalTop     = $G.Folder + ' abc' + $branchGroup + $Sep + $G.Model + ' Opus 5.5 high ' + $G.Fast + $Sep + $G.Email + ' user@example.com'
    $normalContext = $G.Context + ' Context ' + (Get-BarText) + ' 42%'
    $normalUsage   = $G.Usage5h + ' 5h ' + (Get-BarText) + ' 12%' + $Sep + $G.Usage7d + ' 7d ' + (Get-BarText) + ' 10%'
    $normalBottom  = $normalContext + $Sep + $normalUsage
    $normalCompact = $G.Context + ' 42%' + $Sep + $G.Usage5h + ' 5h 12%' + $Sep + $G.Usage7d + ' 7d 10%'
    $loading       = $G.Usage5h + ' 5h loading..' + $Sep + $G.Usage7d + ' 7d loading..'
    $reset5h       = Get-ResetText 1796189400            # samples/normal.json 의 five_hour.resets_at
    $reset7d       = Get-ResetText 1796342400 -WithDay   # samples/normal.json 의 seven_day.resets_at
    # samples/normal.json 의 Compact 한 줄과 Full 세 줄 (여러 검사에서 같이 쓴다)
    $compactLine   = $G.Folder + ' abc' + $branchCompact + ' ' + $G.Model + ' Opus' + $Sep + $normalCompact
    $fullLines     = @(
        $normalTop,
        ($normalContext + ' 84k/200k' + $Sep + $G.Cache + ' cache 91%' + $Sep + $G.Duration + ' 1h 12m' + $Sep + $G.Session + ' my-session'),
        ($G.Usage5h + ' 5h ' + (Get-BarText) + ' 12% ' + $reset5h + $Sep + $G.Usage7d + ' 7d ' + (Get-BarText) + ' 10% ' + $reset7d + $Sep + $G.Date + ' ' + $DateText)
    )

    # ------------------------------------------------------------------
    Write-Section ('[2] 샘플 x 모드  <' + $Engine.Label + '>')
    # ------------------------------------------------------------------
    $cases = @(
        @{ Sample = 'normal.json'; Mode = 'compact'; Expected = @($compactLine) },
        @{ Sample = 'normal.json'; Mode = 'default'; Expected = @($normalTop, $normalBottom) },
        @{ Sample = 'normal.json'; Mode = 'full'; Expected = $fullLines },

        # 사용량 없음: rate_limits 가 오지 않는 계정. 한글 폴더, effort 없음, 세션 이름 없음. 리셋 시각도 없다.
        @{ Sample = 'no-rate-limits.json'; Mode = 'compact'; Expected = @(
            ($G.Folder + ' 프로젝트 ' + $G.Model + ' Sonnet' + $Sep + $G.Context + ' 67%')
        ) },
        @{ Sample = 'no-rate-limits.json'; Mode = 'default'; Expected = @(
            ($G.Folder + ' 프로젝트' + $Sep + $G.Model + ' Sonnet 5.5' + $Sep + $G.Email + ' user@example.com'),
            ($G.Context + ' Context ' + (Get-BarText) + ' 67%')
        ) },
        @{ Sample = 'no-rate-limits.json'; Mode = 'full'; Expected = @(
            ($G.Folder + ' 프로젝트' + $Sep + $G.Model + ' Sonnet 5.5' + $Sep + $G.Email + ' user@example.com'),
            ($G.Context + ' Context ' + (Get-BarText) + ' 67% 134k/200k' + $Sep + $G.Cache + ' cache 80%' + $Sep + $G.Duration + ' 25m'),
            ($G.Date + ' ' + $DateText)
        ) },

        # 첫 응답 전: 컨텍스트 값이 null, 사용량 자리에는 loading.. (macOS 경로). 토큰 수는 0 이라 0/200k.
        @{ Sample = 'before-first-response.json'; Mode = 'compact'; Expected = @(
            ($G.Folder + ' my-app ' + $G.Model + ' Opus' + $Sep + $G.Context + ' 0%' + $Sep + $loading)
        ) },
        @{ Sample = 'before-first-response.json'; Mode = 'default'; Expected = @(
            ($G.Folder + ' my-app' + $Sep + $G.Model + ' Opus 5.5 medium' + $Sep + $G.Email + ' user@example.com'),
            ($G.Context + ' Context ' + (Get-BarText) + ' 0%' + $Sep + $loading)
        ) },
        @{ Sample = 'before-first-response.json'; Mode = 'full'; Expected = @(
            ($G.Folder + ' my-app' + $Sep + $G.Model + ' Opus 5.5 medium' + $Sep + $G.Email + ' user@example.com'),
            ($G.Context + ' Context ' + (Get-BarText) + ' 0% 0/200k' + $Sep + $G.Duration + ' 0m'),
            ($loading + $Sep + $G.Date + ' ' + $DateText)
        ) }
    )
    foreach ($case in $cases) {
        $homeDir = New-TestHome ('mode-' + $case.Mode) -Settings ('{ "mode": "' + $case.Mode + '" }')
        $inputBytes = Get-SampleBytes $case.Sample
        if ($case.Sample -eq 'normal.json') { $inputBytes = $normalInput }
        $run = Invoke-Renderer $Engine $homeDir $inputBytes
        Show-Run ($case.Sample + ' / ' + $case.Mode) $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        Add-OutputCheck $checks $run $case.Expected
        Add-CleanLogCheck $checks $run
        # 색은 ESC[39m, 굵게는 ESC[22m 으로 끈다. 전체 리셋(ESC[0m)은 어느 모드에서도 쓰지 않는다.
        Add-Check $checks (-not $run.Text.Contains($Esc + '[0m')) '전체 리셋(ESC[0m) 없음' $run.Text.Replace($Esc, '\e')
        if ($case.Sample -eq 'normal.json' -and $case.Mode -eq 'default') {
            # 이 가짜 홈에는 Claude Code 테마 설정이 없으므로 theme auto 는 Mocha 가 된다.
            # 폴더 / 브랜치 / 이메일의 굵게(ESC[1m ... ESC[22m)와 역할별 색, 바의 색이 모두 이 비교에 들어 있다.
            Add-ColorCheck $checks $run 'mocha'
            Add-Check $checks (-not [System.IO.File]::Exists((Join-Path $run.DataDir 'last-input.json'))) '덤프 꺼짐(기본)'
        }
        Write-Checks $checks
    }

    # ------------------------------------------------------------------
    Write-Section ('[3] 오류 대체 출력  <' + $Engine.Label + '>')
    # ------------------------------------------------------------------
    $homeDir = New-TestHome 'errors' -Settings '{ "mode": "full" }'

    $run = Invoke-Renderer $Engine $homeDir (Get-SampleBytes 'broken.json')
    Show-Run 'broken.json (깨진 JSON)' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-OutputCheck $checks $run @($G.Folder + ' abc' + $Sep + $G.Model + ' Opus 5.5') '폴더와 모델만 출력'
    Add-Check $checks (-not $run.Text.Contains($Esc)) '색, 굵게 없음'
    Add-LoggedCheck $checks $run 'main'
    Write-Checks $checks

    $run = Invoke-Renderer $Engine $homeDir (Get-SampleBytes 'empty.json')
    Show-Run 'empty.json (빈 입력)' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-OutputCheck $checks $run @('jin-claude-statusline: error') '고정 문구 출력'
    Add-LoggedCheck $checks $run 'main'
    Write-Checks $checks

    # error.log 가 150줄 있는 상태에서 오류가 한 건 더 나면 -> 최근 100줄만 남아야 한다.
    $logPath = Join-Path (Join-Path (Join-Path $homeDir '.claude') $AppName) 'error.log'
    [System.IO.File]::WriteAllLines($logPath, [string[]]@(1..150 | ForEach-Object { 'old line ' + $_ }), $Utf8NoBom)
    $run = Invoke-Renderer $Engine $homeDir (Get-SampleBytes 'empty.json') -KeepLog
    Show-Run 'error.log 150줄 + 오류 1건' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    $capped = ($run.LogLines.Count -eq 100 -and $run.LogLines[0] -eq 'old line 52' -and $run.LogLines[99].Contains('[main]'))
    Add-Check $checks $capped 'error.log 최근 100줄만 유지' ('줄 수 = ' + $run.LogLines.Count + ', 첫 줄 = ' + $run.LogLines[0])
    Write-Checks $checks

    # ------------------------------------------------------------------
    Write-Section ('[4] 설정 로딩  <' + $Engine.Label + '>')
    # ------------------------------------------------------------------
    # 스크립트만 복사한 폴더(config.default.json 없음)와, 깨진 config.default.json 을 둔 폴더.
    # 두 폴더 모두 palettes 폴더가 없으므로 색은 내장 Mocha 로 나오고 [theme] 로그가 남는다(NoThemes 로 표시).
    $noConfigScript = Join-Path (Join-Path $Sandbox 'noconfig') 'statusline.ps1'
    $badConfigScript = Join-Path (Join-Path $Sandbox 'badconfig') 'statusline.ps1'
    foreach ($copy in @($noConfigScript, $badConfigScript)) {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $copy))
        [System.IO.File]::Copy($ScriptPath, $copy, $true)
    }
    [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $badConfigScript) 'config.default.json'), '{ "mode": "full", "modes": ', $Utf8NoBom)

    $settingsCases = @(
        @{ Title = '개인 설정 파일 없음 -> config.default.json 의 mode'; Home = (New-TestHome 'cfg-none'); Expected = @($normalTop, $normalBottom); Logged = '' },
        @{ Title = '개인 설정 mode 대문자 FULL -> full'; Home = (New-TestHome 'cfg-upper' -Settings '{ "mode": "FULL" }'); Lines = 3; Logged = '' },
        @{ Title = '개인 설정에 BOM -> 그대로 읽힘 (compact)'; Home = (New-TestHome 'cfg-bom' -Settings '{ "mode": "compact" }' -SettingsWithBom); Lines = 1; Logged = '' },
        @{ Title = '개인 설정이 깨진 JSON -> default'; Home = (New-TestHome 'cfg-broken' -Settings '{ "mode": '); Expected = @($normalTop, $normalBottom); Logged = 'config' },
        @{ Title = '모르는 mode 값 "wide" -> default'; Home = (New-TestHome 'cfg-wide' -Settings '{ "mode": "wide" }'); Expected = @($normalTop, $normalBottom); Logged = 'config' },
        @{ Title = 'config.default.json 없음 + mode full -> 내장 Default'; Home = (New-TestHome 'cfg-nofile' -Settings '{ "mode": "full" }'); Script = $noConfigScript; NoThemes = $true; Expected = @($normalTop, $normalBottom); Logged = 'config' },
        @{ Title = 'config.default.json 깨짐 -> 내장 Default'; Home = (New-TestHome 'cfg-badfile'); Script = $badConfigScript; NoThemes = $true; Expected = @($normalTop, $normalBottom); Logged = 'config' },
        @{ Title = 'icons: none -> 아이콘만 빠짐'; Home = (New-TestHome 'cfg-icons' -Settings '{ "icons": "none" }'); Logged = ''; Expected = @(
            ('abc' + $branchGroup.Replace($G.Branch + ' ', '') + $Sep + 'Opus 5.5 high fast' + $Sep + 'user@example.com'),
            ('Context ' + (Get-BarText) + ' 42%' + $Sep + '5h ' + (Get-BarText) + ' 12%' + $Sep + '7d ' + (Get-BarText) + ' 10%')
        ) }
    )
    foreach ($case in $settingsCases) {
        $scriptFile = $ScriptPath
        if ($case.ContainsKey('Script')) { $scriptFile = $case.Script }
        $run = Invoke-Renderer $Engine $case.Home $normalInput -ScriptFile $scriptFile
        Show-Run $case.Title $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        if ($case.ContainsKey('Expected')) { Add-OutputCheck $checks $run $case.Expected }
        if ($case.ContainsKey('Lines')) { Add-Check $checks ($run.Lines.Count -eq $case.Lines) ($case.Lines.ToString() + '줄 출력') ('줄 수 = ' + $run.Lines.Count) }
        if ($case.Logged.Length -gt 0) { Add-LoggedCheck $checks $run $case.Logged } else { Add-CleanLogCheck $checks $run }
        if ($case.ContainsKey('NoThemes')) {
            # 테마 파일이 없어도 색은 내장 Mocha 로 그대로 나와야 한다.
            Add-ColorCheck $checks $run 'mocha'
            Add-LoggedCheck $checks $run 'theme' 'cannot read'
        }
        Write-Checks $checks
    }

    # ------------------------------------------------------------------
    Write-Section ('[5] 테마, 색, 바  <' + $Engine.Label + '>')
    # ------------------------------------------------------------------
    # 테마 파일이 잘못된 경우를 보기 위한 폴더: 스크립트와 config.default.json 은 그대로 복사하고 palettes 만 바꾼다.
    #   latte.json  : 깨진 JSON
    #   frappe.json : folder 만 올바른 색, branch 는 형식이 틀린 값, 나머지 역할은 없음
    $badThemeDir = Join-Path $Sandbox 'badtheme'
    $badThemeScript = Join-Path $badThemeDir 'statusline.ps1'
    [void][System.IO.Directory]::CreateDirectory((Join-Path $badThemeDir 'palettes'))
    [System.IO.File]::Copy($ScriptPath, $badThemeScript, $true)
    [System.IO.File]::Copy($ConfigPath, (Join-Path $badThemeDir 'config.default.json'), $true)
    [System.IO.File]::WriteAllText((Join-Path (Join-Path $badThemeDir 'palettes') 'latte.json'), '{ "name": "latte", "colors": ', $Utf8NoBom)
    #                 barColors 는 형식이 틀린 색과 모르는 역할뿐이라 둘 다 무시된다.
    [System.IO.File]::WriteAllText((Join-Path (Join-Path $badThemeDir 'palettes') 'frappe.json'), '{ "name": "frappe", "colors": { "folder": "#ff0000", "branch": "red" }, "barColors": { "contextOk": "pink", "folder": "#123456" } }', $Utf8NoBom)

    # samples/normal.json 을 Default 모드로 그린 출력이 기대한 flavor / 색 깊이의 색 시퀀스와 정확히 같은지 본다.
    #   Flavor : 기대하는 flavor            Depth  : 기대하는 색 깊이(생략하면 truecolor)
    #   Script : 다른 폴더의 스크립트로 실행   Logged : error.log 에 남아야 하는 기록(생략하면 로그가 없어야 한다)
    $themeCases = @(
        # theme 을 직접 지정한 경우
        @{ Title = 'theme: latte'; Home = (New-TestHome 'theme-latte' -Settings '{ "theme": "latte" }'); Flavor = 'latte' },
        @{ Title = 'theme: frappe'; Home = (New-TestHome 'theme-frappe' -Settings '{ "theme": "frappe" }'); Flavor = 'frappe' },
        @{ Title = 'theme: macchiato'; Home = (New-TestHome 'theme-macchiato' -Settings '{ "theme": "macchiato" }'); Flavor = 'macchiato' },
        @{ Title = 'theme: mocha + Claude 테마 light -> 지정한 mocha 가 우선'; Home = (New-TestHome 'theme-mocha' -Settings '{ "theme": "mocha" }' -ClaudeSettings '{ "theme": "light" }'); Flavor = 'mocha' },

        # theme: auto (기본값) - Claude Code 의 테마 설정을 따라간다.
        @{ Title = 'auto + settings.json theme light -> latte'; Home = (New-TestHome 'auto-light' -ClaudeSettings '{ "theme": "light" }'); Flavor = 'latte' },
        @{ Title = 'auto + settings.json dark, ~/.claude.json light -> mocha (settings.json 우선)'; Home = (New-TestHome 'auto-dark' -ClaudeSettings '{ "theme": "dark" }' -AccountTheme 'light'); Flavor = 'mocha' },
        @{ Title = 'auto + settings.json 깨짐, ~/.claude.json light-daltonized -> latte'; Home = (New-TestHome 'auto-legacy' -ClaudeSettings '{ "theme": ' -AccountTheme 'light-daltonized'); Flavor = 'latte' },

        # 색 깊이
        @{ Title = 'colorDepth: ANSI16 -> 16색 코드'; Home = (New-TestHome 'depth-ansi16' -Settings '{ "colorDepth": "ANSI16" }'); Flavor = 'mocha'; Depth = 'ansi16' },

        # 잘못된 값: 로그를 남기고 기본값(theme auto -> mocha, truecolor, block 3/4 높이 10칸, 하이라이트 없음)으로 그린다.
        @{ Title = '모르는 theme / colorDepth / bar.style / bar.height / highlight, bar.width 0 -> 기본값'; Home = (New-TestHome 'theme-invalid' -Settings '{ "theme": "solarized", "colorDepth": "256", "bar": { "style": "dots", "height": "tall", "width": 0 }, "highlight": { "style": "neon", "shape": "star" } }'); Flavor = 'mocha'; Logged = @(
            @{ Source = 'config'; Text = 'unknown theme' },
            @{ Source = 'config'; Text = 'unknown colorDepth' },
            @{ Source = 'config'; Text = 'unknown bar.style' },
            @{ Source = 'config'; Text = 'unknown bar.height' },
            @{ Source = 'config'; Text = 'invalid bar.width' },
            @{ Source = 'config'; Text = 'unknown highlight.style' },
            @{ Source = 'config'; Text = 'unknown highlight.shape' }
        ) },

        # 테마 파일이 깨졌으면 내장 Mocha 색으로 그린다.
        @{ Title = 'palettes/latte.json 깨짐 -> 내장 Mocha'; Home = (New-TestHome 'theme-broken' -Settings '{ "theme": "latte" }'); Script = $badThemeScript; Flavor = 'mocha'; Logged = @(
            @{ Source = 'theme'; Text = 'cannot read' }
        ) }
    )
    foreach ($case in $themeCases) {
        $depth = 'truecolor'
        if ($case.ContainsKey('Depth')) { $depth = $case.Depth }
        $scriptFile = $ScriptPath
        if ($case.ContainsKey('Script')) { $scriptFile = $case.Script }
        $run = Invoke-Renderer $Engine $case.Home $normalInput -ScriptFile $scriptFile
        Show-Run $case.Title $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        Add-ColorCheck $checks $run $case.Flavor $depth
        if ($case.ContainsKey('Logged')) {
            foreach ($entry in $case.Logged) { Add-LoggedCheck $checks $run $entry.Source $entry.Text }
        } else {
            Add-CleanLogCheck $checks $run
        }
        Write-Checks $checks
    }

    # 테마 파일에 역할이 일부만 있는 경우: 있는 역할(folder)만 그 색이 되고 나머지는 내장 Mocha 로 남는다.
    $run = Invoke-Renderer $Engine (New-TestHome 'theme-partial' -Settings '{ "theme": "frappe" }') $normalInput -ScriptFile $badThemeScript
    Show-Run 'palettes/frappe.json 에 folder 만 있음 -> 나머지는 내장 Mocha' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    # 기대값: Mocha 출력에서 폴더 색(맨 처음 나오는 색 시퀀스) 하나만 #ff0000 으로 바꾼 것.
    # (Mocha 는 folder 와 paceOk 가 같은 green 이라, 뒤에 나오는 사용량 색까지 바뀌지 않게 첫 번째만 바꾼다.)
    $expected = Get-ExpectedNormalDefault 'mocha'
    $mochaFolder = Get-ColorOn 'mocha' 'folder'
    $at = $expected.IndexOf($mochaFolder, [System.StringComparison]::Ordinal)
    $expected = $expected.Substring(0, $at) + $Esc + '[38;2;255;0;0m' + $expected.Substring($at + $mochaFolder.Length)
    Add-ExactCheck $checks $run $expected '폴더만 #ff0000, 나머지는 Mocha'
    Add-LoggedCheck $checks $run 'theme' 'missing or invalid'
    Add-LoggedCheck $checks $run 'theme' 'invalid barColors'
    Write-Checks $checks

    # bar.style round: smooth 바의 양 끝에 반원 마개가 붙는다(Powerline 글자를 그리는 터미널용 옵션).
    # 마개 색을 모두 보려고 세 가지 채움을 한 번에 넣는다.
    #   Context 100% : 다 참   -> 양쪽 마개 모두 채운 부분 색
    #   5h 12%       : 일부 참 -> 왼쪽만 채운 부분 색, 오른쪽은 트랙 색 (경과 50% 라서 paceOk)
    #   7d 0%        : 비어 있음 -> 양쪽 마개 모두 트랙 색 (resets_at 없음 -> paceOk)
    $roundInput = Get-UsageInput -Context 100 -FiveHour 12 -FiveHourReset 9000 -SevenDay 0 -SevenDayReset $null
    $run = Invoke-Renderer $Engine (New-TestHome 'bar-round' -Settings '{ "bar": { "style": "round" } }') $roundInput
    Show-Run 'bar.style: round -> 양 끝 반원 마개' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-OutputCheck $checks $run @(
        $normalTop,
        # 컨텍스트 100% 라서 뒤에 경고(⚠ /compact)도 붙는다.
        ($G.Context + ' Context ' + (Get-RoundBarText 10 0) + ' 100% ' + $G.Warn + ' /compact' + $Sep + $G.Usage5h + ' 5h ' + (Get-RoundBarText 1 2) + ' 12%' + $Sep + $G.Usage7d + ' 7d ' + (Get-RoundBarText 0 0) + ' 0%')
    )
    $meters = @(
        @('Context', (Get-ExpectedRoundMeter 'mocha' 'contextDanger' 100 10 0), '100% 양쪽 마개 채운 색'),
        @('5h', (Get-ExpectedRoundMeter 'mocha' 'paceOk' 12 1 2), '12% 왼쪽만 채운 색'),
        @('7d', (Get-ExpectedRoundMeter 'mocha' 'paceOk' 0 0 0), '0% 양쪽 마개 트랙 색')
    )
    foreach ($meter in $meters) {
        $wanted = [string]$meter[0] + ' ' + [string]$meter[1]
        Add-Check $checks ($run.Text.Contains($wanted)) ('round ' + [string]$meter[2]) ("기대:`n" + $wanted.Replace($Esc, '\e') + "`n실제:`n" + $run.Text.Replace($Esc, '\e'))
    }
    Add-CleanLogCheck $checks $run
    Write-Checks $checks

    # bar.style smooth: 1/8칸 단위로 채우는 바(칸 높이를 꽉 채우고, 빈 부분은 배경색 트랙). 대문자로 적어도 알아듣는다.
    $run = Invoke-Renderer $Engine (New-TestHome 'bar-smooth' -Settings '{ "bar": { "style": "SMOOTH" } }') $normalInput
    Show-Run 'bar.style: SMOOTH -> 1/8칸 단위 바' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-OutputCheck $checks $run @(
        $normalTop,
        ($G.Context + ' Context ' + (Get-SmoothBarText 4 2) + ' 42%' + $Sep + $G.Usage5h + ' 5h ' + (Get-SmoothBarText 1 2) + ' 12%' + $Sep + $G.Usage7d + ' 7d ' + (Get-SmoothBarText 1 0) + ' 10%')
    )
    $wanted = 'Context ' + (Get-ExpectedSmoothMeter 'mocha' 'contextOk' 42 4 2)
    Add-Check $checks ($run.Text.Contains($wanted)) 'smooth 바의 색(트랙은 배경색)' ("기대:`n" + $wanted.Replace($Esc, '\e') + "`n실제:`n" + $run.Text.Replace($Esc, '\e'))
    Add-CleanLogCheck $checks $run
    Write-Checks $checks

    # 기본 모양(block)의 칸 수만 바꾼 경우(5칸). 채운 칸 = 반올림(% / 20): 42% -> 2칸, 12% -> 1칸(0.6), 10% -> 1칸(0.5 는 올림)
    $run = Invoke-Renderer $Engine (New-TestHome 'bar-width5' -Settings '{ "bar": { "width": 5 } }') $normalInput
    Show-Run 'bar: 기본 모양 5칸' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-OutputCheck $checks $run @(
        $normalTop,
        ($G.Context + ' Context ' + (Get-BarText 5) + ' 42%' + $Sep + $G.Usage5h + ' 5h ' + (Get-BarText 5) + ' 12%' + $Sep + $G.Usage7d + ' 7d ' + (Get-BarText 5) + ' 10%')
    )
    # 채운 칸 수와 색. block 바는 배경색을 쓰지 않는다: 채운 칸은 채운 부분 색, 빈 칸은 barEmpty 글자색.
    $meters = @(
        @('Context', (Get-ExpectedMeter 'mocha' 'contextOk' 42 2 -Width 5), '42% = 2칸'),
        @('5h', (Get-ExpectedMeter 'mocha' 'paceOk' 12 1 -Width 5), '12% = 1칸'),
        @('7d', (Get-ExpectedMeter 'mocha' 'paceOk' 10 1 -Width 5), '10% = 1칸')
    )
    foreach ($meter in $meters) {
        $wanted = [string]$meter[0] + ' ' + [string]$meter[1]
        Add-Check $checks ($run.Text.Contains($wanted)) ('5칸 ' + [string]$meter[2]) ("기대:`n" + $wanted.Replace($Esc, '\e') + "`n실제:`n" + $run.Text.Replace($Esc, '\e'))
    }
    Add-Check $checks (-not $run.Text.Contains($Esc + '[48;')) 'block 바는 배경색 없음' $run.Text.Replace($Esc, '\e')
    Add-CleanLogCheck $checks $run
    Write-Checks $checks

    # block 바의 칸 수와 글자를 개인 설정으로 바꾼 경우(5칸): 42% -> 2칸, 12% -> 1칸, 10% -> 1칸
    # bar.height 도 함께 적었지만, 글자를 직접 준 bar.filled / bar.empty 가 우선한다.
    $run = Invoke-Renderer $Engine (New-TestHome 'bar-custom' -Settings '{ "bar": { "style": "block", "height": "1/2", "width": 5, "filled": "#", "empty": "-" } }') $normalInput
    Show-Run 'bar: block 5칸, 글자 # 와 - (bar.height 보다 우선)' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-OutputCheck $checks $run @(
        $normalTop,
        ($G.Context + ' Context ##--- 42%' + $Sep + $G.Usage5h + ' 5h #---- 12%' + $Sep + $G.Usage7d + ' 7d #---- 10%')
    )
    Add-CleanLogCheck $checks $run
    Write-Checks $checks

    # bar.height: block 바의 높이(칸 글자)만 바꾼 경우. 채운 칸 수와 색은 기본(3/4 높이)과 같고 글자만 다르다.
    #   Name : 가짜 홈 폴더 이름(높이 값의 '/' 는 폴더 이름에 쓸 수 없어서 따로 둔다)
    $heightCases = @(
        @{ Name = 'full'; Height = 'full'; Glyph = $G.BarFull },
        @{ Name = '58'; Height = '5/8'; Glyph = $G.Bar58 },
        @{ Name = 'half'; Height = '1/2'; Glyph = $G.BarHalf },
        @{ Name = 'line'; Height = 'LINE'; Glyph = $G.BarLine }    # 대문자로 적어도 알아듣는다
    )
    foreach ($case in $heightCases) {
        $run = Invoke-Renderer $Engine (New-TestHome ('bar-height-' + $case.Name) -Settings ('{ "bar": { "height": "' + $case.Height + '" } }')) $normalInput
        Show-Run ('bar.height: ' + $case.Height) $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        $barText = Get-BarText 10 $case.Glyph
        Add-OutputCheck $checks $run @(
            $normalTop,
            ($G.Context + ' Context ' + $barText + ' 42%' + $Sep + $G.Usage5h + ' 5h ' + $barText + ' 12%' + $Sep + $G.Usage7d + ' 7d ' + $barText + ' 10%')
        )
        $wanted = 'Context ' + (Get-ExpectedMeter 'mocha' 'contextOk' 42 4 -Glyph $case.Glyph)
        Add-Check $checks ($run.Text.Contains($wanted)) '42% = 4칸, 색은 기본 높이와 같음' ("기대:`n" + $wanted.Replace($Esc, '\e') + "`n실제:`n" + $run.Text.Replace($Esc, '\e'))
        Add-CleanLogCheck $checks $run
        Write-Checks $checks
    }

    # 상태에 따른 색. 컨텍스트는 사용률만(70% 부터 Warn, 90% 부터 Danger),
    # 사용량은 "사용률 - 창의 경과율" 로 정한다(-10%p 이하 Ok, +10%p 이하 Warn, 그보다 크면 Danger, 90% 이상은 항상 Danger).
    #   Reset5h / Reset7d : 고정 시각에서 몇 초 뒤에 리셋되는지. 9000초 / 302400초 뒤면 두 창 모두 절반(50%)이 지난 것이다.
    #                       $null 이면 resets_at 이 없는 입력(경과율을 모르므로 Ok, 90% 이상만 Danger).
    #   Context / FiveHour / SevenDay : @(사용률, 채운 칸 수, 기대하는 역할)
    #       채운 칸 = 반올림(사용률 / 10). 예: 69% -> 7칸, 41% -> 4칸, 95% -> 10칸
    $stateHome = New-TestHome 'state'
    $stateCases = @(
        @{ Title = '경과 50%: Context 69, 5h 40(-10%p), 7d 41(-9%p)'; Reset5h = 9000; Reset7d = 302400
           Context = @(69, 7, 'contextOk'); FiveHour = @(40, 4, 'paceOk'); SevenDay = @(41, 4, 'paceWarn') },
        @{ Title = '경과 50%: Context 70, 5h 60(+10%p), 7d 61(+11%p)'; Reset5h = 9000; Reset7d = 302400
           Context = @(70, 7, 'contextWarn'); FiveHour = @(60, 6, 'paceWarn'); SevenDay = @(61, 6, 'paceDanger') },
        @{ Title = '경과 100%: Context 90, 5h 90(90% 이상), 7d 89(-11%p)'; Reset5h = 0; Reset7d = 0
           Context = @(90, 9, 'contextDanger'); FiveHour = @(90, 9, 'paceDanger'); SevenDay = @(89, 9, 'paceOk') },
        @{ Title = 'resets_at 없음: Context 89, 5h 50, 7d 95(90% 이상)'; Reset5h = $null; Reset7d = $null
           Context = @(89, 9, 'contextWarn'); FiveHour = @(50, 5, 'paceOk'); SevenDay = @(95, 10, 'paceDanger') },
        # 바의 양 끝값: 100% 면 채운 칸만 10개, 0% 면 빈 칸만 10개다.
        @{ Title = 'resets_at 없음: Context 100, 5h 100, 7d 0'; Reset5h = $null; Reset7d = $null
           Context = @(100, 10, 'contextDanger'); FiveHour = @(100, 10, 'paceDanger'); SevenDay = @(0, 0, 'paceOk') }
    )
    foreach ($case in $stateCases) {
        $inputBytes = Get-UsageInput -Context $case.Context[0] -FiveHour $case.FiveHour[0] -FiveHourReset $case.Reset5h -SevenDay $case.SevenDay[0] -SevenDayReset $case.Reset7d
        $run = Invoke-Renderer $Engine $stateHome $inputBytes
        Show-Run $case.Title $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        # @(라벨, 이 검사의 @(사용률, 채운 칸 수, 역할))
        $meters = @(
            @('Context', $case.Context),
            @('5h', $case.FiveHour),
            @('7d', $case.SevenDay)
        )
        foreach ($meter in $meters) {
            $label = [string]$meter[0]
            $percent = [int]$meter[1][0]
            $filled = [int]$meter[1][1]
            $role = [string]$meter[1][2]
            $wanted = $label + ' ' + (Get-ExpectedMeter 'mocha' $role $percent $filled)
            Add-Check $checks ($run.Text.Contains($wanted)) ($label + ' ' + [string]$percent + '% = ' + $role + ', ' + [string]$filled + '칸') ("기대:`n" + $wanted.Replace($Esc, '\e') + "`n실제:`n" + $run.Text.Replace($Esc, '\e'))
        }
        Add-CleanLogCheck $checks $run
        Write-Checks $checks
    }

    # 하이라이트(highlight): 폴더 / 브랜치 / 모델 / 계정 뒤의 배경색.
    # 기본값이 none 이라, 위의 다른 검사는 모두 "하이라이트를 끈 출력이 예전과 같은지"를 함께 본다.
    #   Flavor / Depth : 기대하는 색        Style / Shape : 기대하는 모양(ansi16 이면 설정과 달리 solid)
    #   Contains       : (있으면) 출력에 들어 있어야 하는 글자와 검사 이름. 계산 함수와 따로 손으로 계산한 값이다.
    $highlightCases = @(
        # 모양(shape)을 적지 않으면 round. Latte 의 solid 는 글자색이 밝은 바탕색(base #eff1f5)이다.
        @{ Title = 'highlight solid (모양 기본 round), latte'; Name = 'hl-solid'; Settings = '{ "theme": "latte", "highlight": { "style": "solid" } }'
           Flavor = 'latte'; Style = 'solid'; Shape = 'round' },
        # 폴더 tint = green #40a02b 22% + base #eff1f5 78% = (201, 223, 201)
        #   R: (64*22 + 239*78 + 50) / 100 = 201   G: (160*22 + 241*78 + 50) / 100 = 223.68 -> 223   B: (43*22 + 245*78 + 50) / 100 = 201.06 -> 201
        @{ Title = 'highlight tint + square, latte'; Name = 'hl-tint'; Settings = '{ "theme": "latte", "highlight": { "style": "tint", "shape": "square" } }'
           Flavor = 'latte'; Style = 'tint'; Shape = 'square'; Contains = @(($Esc + '[48;2;201;223;201m'), 'Latte 폴더 tint 배경 = (201, 223, 201)') },
        # 대문자로 적어도 알아듣는다.
        @{ Title = 'highlight TINT-TEXT + SLANTED, mocha'; Name = 'hl-tinttext'; Settings = '{ "highlight": { "style": "TINT-TEXT", "shape": "SLANTED" } }'
           Flavor = 'mocha'; Style = 'tint-text'; Shape = 'slanted' },
        # 16색에는 연한 색이 없어서 tint 를 solid 로 그린다(배경 = 역할의 16색 배경, 글자 = 검정).
        @{ Title = 'colorDepth ansi16 + highlight tint + pointed -> solid'; Name = 'hl-ansi16'; Settings = '{ "colorDepth": "ansi16", "highlight": { "style": "tint", "shape": "pointed" } }'
           Flavor = 'mocha'; Depth = 'ansi16'; Style = 'solid'; Shape = 'pointed' }
    )
    foreach ($case in $highlightCases) {
        $depth = 'truecolor'
        if ($case.ContainsKey('Depth')) { $depth = $case.Depth }
        $run = Invoke-Renderer $Engine (New-TestHome $case.Name -Settings $case.Settings) $normalInput
        Show-Run $case.Title $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        Add-ExactCheck $checks $run (Get-ExpectedHighlightNormal $case.Flavor $case.Style $case.Shape $depth) ('색 시퀀스 일치(' + $case.Style + ', ' + $case.Shape + ', ' + $case.Flavor + ', ' + $depth + ')')
        if ($case.ContainsKey('Contains')) {
            Add-Check $checks ($run.Text.Contains([string]$case.Contains[0])) ([string]$case.Contains[1]) $run.Text.Replace($Esc, '\e')
        }
        Add-CleanLogCheck $checks $run
        Write-Checks $checks
    }

    # 아이콘을 끈 경우 + round-plain(일반 유니코드 반원 마개): 하이라이트 안에는 글자만 들어간다.
    $run = Invoke-Renderer $Engine (New-TestHome 'hl-noicons' -Settings '{ "icons": "none", "highlight": { "style": "solid", "shape": "round-plain" } }') $normalInput
    Show-Run 'icons: none + highlight solid + round-plain' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    $plainTop = Get-PlainHighlight 'round-plain' 'abc'
    if ($HasGit) { $plainTop += $Sep + (Get-PlainHighlight 'round-plain' 'master') }
    $plainTop += $Sep + (Get-PlainHighlight 'round-plain' 'Opus 5.5') + ' high fast' + $Sep + (Get-PlainHighlight 'round-plain' 'user@example.com')
    Add-OutputCheck $checks $run @(
        $plainTop,
        ('Context ' + (Get-BarText) + ' 42%' + $Sep + '5h ' + (Get-BarText) + ' 12%' + $Sep + '7d ' + (Get-BarText) + ' 10%')
    )
    $wanted = Get-ExpectedHighlight 'mocha' 'folder' 'solid' 'round-plain' '' 'abc' -Bold
    Add-Check $checks ($run.Text.StartsWith($wanted, [System.StringComparison]::Ordinal)) '폴더 하이라이트 색(아이콘 없음)' ("기대:`n" + $wanted.Replace($Esc, '\e') + "`n실제:`n" + $run.Text.Replace($Esc, '\e'))
    Add-CleanLogCheck $checks $run
    Write-Checks $checks

    # ------------------------------------------------------------------
    Write-Section ('[6] 모드 선택, hide, 컨텍스트 경고, 좁은 터미널  <' + $Engine.Label + '>')
    # ------------------------------------------------------------------
    # 아래 목록의 검사를 같은 방식으로 실행한다.
    #   Name     : 가짜 홈 폴더 이름                 Settings : 개인 설정(생략하면 파일 없음)
    #   Input    : stdin (생략하면 samples/normal.json)
    #   Env      : 렌더러에 넣을 환경변수(CLAUDE_SL_MODE, COLUMNS). 러너는 이 둘을 지우고 실행하므로 여기서만 들어간다.
    #   Expected : ESC 를 뺀 기대 줄들               Logged   : error.log 에 [config] 와 함께 남아야 하는 글자(생략하면 로그 없음)
    #   Has / HasNot : @{ 검사 이름 = 출력(ESC 포함)에 들어 있어야 / 없어야 하는 글자 }

    # 컨텍스트 경고 검사용 입력: 컨텍스트 사용률만 바꾸고 사용량은 샘플과 같게 둔다(5h 12% / 7d 10%, 둘 다 paceOk).
    $hintInput = { param([int]$percent) Get-UsageInput -Context $percent -FiveHour 12 -FiveHourReset 9000 -SevenDay 10 -SevenDayReset 162000 }
    $warnOn = Get-ColorOn 'mocha' 'contextWarn'
    $dangerOn = Get-ColorOn 'mocha' 'contextDanger'

    # 토큰 수 표기 검사용 입력: 1099999 토큰 / 150만 토큰 창 -> '1M/1.5M' (100만 이상은 0.1M 단위 내림)
    $normalText = $Utf8NoBom.GetString($normalInput)
    $tokenText = $normalText.Replace('"total_input_tokens": 84000', '"total_input_tokens": 1099999').Replace('"context_window_size": 200000', '"context_window_size": 1500000')
    if ($tokenText -eq $normalText) { throw 'samples/normal.json 에서 토큰 값을 찾지 못했습니다.' }
    $tokenInput = $Utf8NoBom.GetBytes($tokenText)

    # 좁은 터미널 검사용 입력: 한글 폴더 샘플. Default 윗줄의 폭은 49칸이다.
    #   📁(2) + 공백 + 프로젝트(한글 4자 x 2 = 8) = 11, ' │ ' 3, 🤖(2) + ' Sonnet 5.5'(11) = 13, ' │ ' 3, 👤(2) + ' user@example.com'(17) = 19
    #   COLUMNS 53 -> 한도 49 = 딱 맞음, COLUMNS 52 -> 한도 48 = 1칸 넘침. 한글을 1칸으로 세면 45칸이라 둘 다 맞아 버린다.
    $hangulInput  = Get-SampleBytes 'no-rate-limits.json'
    $hangulTop    = $G.Folder + ' 프로젝트' + $Sep + $G.Model + ' Sonnet 5.5'
    $hangulBottom = $G.Context + ' Context ' + (Get-BarText) + ' 67%'

    # Full 의 줄 폭(COLUMNS 70 -> 한도 66): 윗줄 62칸(맞음. git 이 없어 브랜치가 빠지면 50칸), 둘째 줄 77칸(session 을 빼면 61칸), 셋째 줄 78칸(date 를 빼면 63칸).
    $fullUsageNoDate = $G.Usage5h + ' 5h ' + (Get-BarText) + ' 12% ' + $reset5h + $Sep + $G.Usage7d + ' 7d ' + (Get-BarText) + ' 10% ' + $reset7d

    $stage4Cases = @(
        # --- 모드 선택: CLAUDE_SL_MODE 가 설정의 mode 보다 우선 ---
        @{ Title = 'CLAUDE_SL_MODE=COMPACT + 개인 설정 full -> compact (환경변수 우선)'; Name = 'm4-env-compact'; Settings = '{ "mode": "full" }'
           Env = @{ CLAUDE_SL_MODE = 'COMPACT' }; Expected = @($compactLine) },
        @{ Title = 'CLAUDE_SL_MODE=wide (모르는 값) -> 개인 설정의 full'; Name = 'm4-env-wide'; Settings = '{ "mode": "full" }'
           Env = @{ CLAUDE_SL_MODE = 'wide' }; Expected = $fullLines; Logged = 'unknown CLAUDE_SL_MODE' },

        # --- Compact 의 짧은 표시: 아이콘을 끄면 컨텍스트 아이콘 자리에 'Context' 라벨 ---
        @{ Title = 'compact + icons none -> Context 라벨이 아이콘 자리에'; Name = 'm4-compact-noicons'; Settings = '{ "mode": "compact", "icons": "none" }'
           Expected = @(('abc' + $branchCompact.Replace(' ' + $G.Branch, '') + ' Opus' + $Sep + 'Context 42%' + $Sep + '5h 12%' + $Sep + '7d 10%')) },

        # --- hide: 모든 모드에서 뺀다. 부모(usage5h)를 숨기면 딸린 항목(reset5h)도 숨는다. 모르는 이름은 로그 ---
        @{ Title = 'hide: email, CACHE, usage5h(+ reset5h), 모르는 이름 bogus'; Name = 'm4-hide'; Settings = '{ "mode": "full", "hide": ["email", "CACHE", "usage5h", "bogus"] }'
           Logged = 'unknown items in hide'; Expected = @(
               ($G.Folder + ' abc' + $branchGroup + $Sep + $G.Model + ' Opus 5.5 high ' + $G.Fast),
               ($normalContext + ' 84k/200k' + $Sep + $G.Duration + ' 1h 12m' + $Sep + $G.Session + ' my-session'),
               ($G.Usage7d + ' 7d ' + (Get-BarText) + ' 10% ' + $reset7d + $Sep + $G.Date + ' ' + $DateText)
           ) },

        # --- 토큰 수 표기 ---
        @{ Title = '토큰 1099999 / 1500000 -> 1M/1.5M (full)'; Name = 'm4-tokens'; Settings = '{ "mode": "full" }'; Input = $tokenInput
           Expected = @($fullLines[0], ($normalContext + ' 1M/1.5M' + $Sep + $G.Cache + ' cache 91%' + $Sep + $G.Duration + ' 1h 12m' + $Sep + $G.Session + ' my-session'), $fullLines[2]) },

        # --- 컨텍스트 경고: thresholds.ctxHint(기본 80) 이상이면 '⚠ /compact', 90% 부터 red ---
        @{ Title = '컨텍스트 79% + thresholds.ctxHint "abc" -> 기본 80 이라 경고 없음'; Name = 'm4-hint-79'; Settings = '{ "thresholds": { "ctxHint": "abc" } }'
           Input = (& $hintInput 79); Logged = 'invalid thresholds.ctxHint'; HasNot = @{ '79% 경고 없음' = $G.Warn } },
        @{ Title = '컨텍스트 80% -> 경고 /compact (peach)'; Name = 'm4-hint-80'; Input = (& $hintInput 80)
           Has = @{ '80% 경고 peach' = ('Context ' + (Get-ExpectedMeter 'mocha' 'contextWarn' 80 8) + ' ' + $warnOn + $G.Warn + ' /compact' + $ColorOff) } },
        @{ Title = '컨텍스트 90% -> 경고 /compact (red)'; Name = 'm4-hint-90'; Input = (& $hintInput 90)
           Has = @{ '90% 경고 red' = ('Context ' + (Get-ExpectedMeter 'mocha' 'contextDanger' 90 9) + ' ' + $dangerOn + $G.Warn + ' /compact' + $ColorOff) } },
        @{ Title = 'thresholds.ctxHint 40 + 컨텍스트 42% -> 경고 (peach)'; Name = 'm4-hint-40'; Settings = '{ "thresholds": { "ctxHint": 40 } }'
           Has = @{ '42% 경고 (기준 40)' = ('Context ' + (Get-ExpectedMeter 'mocha' 'contextOk' 42 4) + ' ' + $warnOn + $G.Warn + ' /compact' + $ColorOff) } },
        @{ Title = 'compact + 컨텍스트 90% -> 경고 글자 없이 % 색만 red'; Name = 'm4-hint-compact'; Settings = '{ "mode": "compact" }'; Input = (& $hintInput 90)
           Has = @{ '% 만 red' = ($G.Context + ' ' + $dangerOn + '90%' + $ColorOff) }; HasNot = @{ '경고 글자 없음' = $G.Warn } },

        # --- 좁은 터미널: COLUMNS - 4 보다 넓은 줄에서 dropOrder 순서로 뺀다 ---
        @{ Title = 'COLUMNS 70 (full): 넘치는 줄에서만 session, date 를 뺌'; Name = 'm4-cols-70'; Settings = '{ "mode": "full" }'; Env = @{ COLUMNS = '70' }
           Expected = @($normalTop, ($normalContext + ' 84k/200k' + $Sep + $G.Cache + ' cache 91%' + $Sep + $G.Duration + ' 1h 12m'), $fullUsageNoDate) },
        @{ Title = 'COLUMNS 20 (full): 뺄 수 있는 것을 모두 빼고 바를 5칸으로'; Name = 'm4-cols-20'; Settings = '{ "mode": "full" }'; Env = @{ COLUMNS = '20' }
           Expected = @(
               ($G.Folder + ' abc' + $branchGroup + $Sep + $G.Model + ' Opus 5.5'),
               ($G.Context + ' Context ' + (Get-BarText 5) + ' 42%'),
               ($G.Usage5h + ' 5h ' + (Get-BarText 5) + ' 12%' + $Sep + $G.Usage7d + ' 7d ' + (Get-BarText 5) + ' 10%')
           ) },
        @{ Title = 'COLUMNS 53 (한글 폴더): 윗줄 49칸이 딱 맞음 -> 그대로'; Name = 'm4-cols-53'; Input = $hangulInput; Env = @{ COLUMNS = '53' }
           Expected = @(($hangulTop + $Sep + $G.Email + ' user@example.com'), $hangulBottom) },
        @{ Title = 'COLUMNS 52 (한글 폴더): 1칸 넘침 -> email 을 뺌 (한글은 2칸)'; Name = 'm4-cols-52'; Input = $hangulInput; Env = @{ COLUMNS = '52' }
           Expected = @($hangulTop, $hangulBottom) },
        @{ Title = 'COLUMNS abc (숫자 아님) -> 줄이지 않음'; Name = 'm4-cols-abc'; Settings = '{ "mode": "full" }'; Env = @{ COLUMNS = 'abc' }; Expected = $fullLines },
        @{ Title = '개인 dropOrder ["Date", "bogus"] + COLUMNS 70 -> date 만 빼고, 남은 넘침은 그대로'; Name = 'm4-cols-custom'
           Settings = '{ "mode": "full", "dropOrder": ["Date", "bogus"] }'; Env = @{ COLUMNS = '70' }; Logged = 'unknown items in dropOrder'
           Expected = @($fullLines[0], $fullLines[1], $fullUsageNoDate) }
    )
    foreach ($case in $stage4Cases) {
        if ($case.ContainsKey('Settings')) { $homeDir = New-TestHome $case.Name -Settings $case.Settings } else { $homeDir = New-TestHome $case.Name }
        $inputBytes = $normalInput
        if ($case.ContainsKey('Input')) { $inputBytes = $case.Input }
        $extraEnv = @{}
        if ($case.ContainsKey('Env')) { $extraEnv = $case.Env }
        $run = Invoke-Renderer $Engine $homeDir $inputBytes -ExtraEnv $extraEnv
        Show-Run $case.Title $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        if ($case.ContainsKey('Expected')) { Add-OutputCheck $checks $run $case.Expected }
        if ($case.ContainsKey('Has')) {
            foreach ($entry in $case.Has.GetEnumerator()) {
                Add-Check $checks ($run.Text.Contains([string]$entry.Value)) ([string]$entry.Key) ("기대:`n" + ([string]$entry.Value).Replace($Esc, '\e') + "`n실제:`n" + $run.Text.Replace($Esc, '\e'))
            }
        }
        if ($case.ContainsKey('HasNot')) {
            foreach ($entry in $case.HasNot.GetEnumerator()) {
                Add-Check $checks (-not $run.Text.Contains([string]$entry.Value)) ([string]$entry.Key) $run.Text.Replace($Esc, '\e')
            }
        }
        if ($case.ContainsKey('Logged')) { Add-LoggedCheck $checks $run 'config' $case.Logged } else { Add-CleanLogCheck $checks $run }
        Write-Checks $checks
    }

    # ------------------------------------------------------------------
    Write-Section ('[7] 입력, 덤프, 계정, git  <' + $Engine.Label + '>')
    # ------------------------------------------------------------------
    # stdin 맨 앞에 BOM 이 붙어 와도 읽힌다.
    $bomInput = [byte[]](@(0xEF, 0xBB, 0xBF) + $normalInput)
    $run = Invoke-Renderer $Engine (New-TestHome 'bom-input') $bomInput
    Show-Run 'stdin 앞에 UTF-8 BOM -> 그대로 읽힘' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-OutputCheck $checks $run @($normalTop, $normalBottom)
    Add-CleanLogCheck $checks $run
    Write-Checks $checks

    # 덤프: CLAUDE_SL_DUMP=1 이면 stdin 이 바이트 그대로 남는다. 깨진 입력도 남는다.
    $homeDir = New-TestHome 'dump'
    foreach ($sample in @('normal.json', 'broken.json')) {
        $inputBytes = Get-SampleBytes $sample
        $run = Invoke-Renderer $Engine $homeDir $inputBytes -ExtraEnv @{ CLAUDE_SL_DUMP = '1' }
        Show-Run ('CLAUDE_SL_DUMP=1 + ' + $sample) $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        $dumpPath = Join-Path $run.DataDir 'last-input.json'
        $same = $false
        if ([System.IO.File]::Exists($dumpPath)) {
            $same = ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($dumpPath)) -ceq [System.Convert]::ToBase64String($inputBytes))
        }
        Add-Check $checks $same 'last-input.json 이 입력과 바이트 단위로 같음'
        Write-Checks $checks
    }

    # 계정 파일 없음: 이메일 항목만 사라지고 오류는 아니다.
    $run = Invoke-Renderer $Engine (New-TestHome 'no-account' -NoAccount) $normalInput
    Show-Run '~/.claude.json 없음 -> 이메일 숨김' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-OutputCheck $checks $run @(($G.Folder + ' abc' + $branchGroup + $Sep + $G.Model + ' Opus 5.5 high ' + $G.Fast), $normalBottom)
    Add-CleanLogCheck $checks $run
    Write-Checks $checks

    if (-not $HasGit) {
        Write-Host '  (git 이 없어 브랜치 검사는 건너뜀)' -ForegroundColor Yellow
        return
    }
    $homeDir = New-TestHome 'git'

    # git 저장소가 아닌 폴더: 브랜치 항목만 사라진다.
    $run = Invoke-Renderer $Engine $homeDir (Get-NormalInput $PlainDir 'sample-plain-0001')
    Show-Run 'git 저장소 아님 -> 브랜치 숨김' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-Check $checks (-not $run.Plain.Contains($G.Branch)) '브랜치 없음' $run.Lines[0]
    Add-CleanLogCheck $checks $run
    Write-Checks $checks

    # 5초 캐시: 캐시 파일에 적힌 브랜치가 5초 이내의 것이면 git 을 실행하지 않고 그 값을 쓴다.
    $session = 'sample-git-0001'
    $cacheFile = Join-Path $TmpDir ($AppName + '-git-' + $session + '.txt')
    [System.IO.File]::WriteAllLines($cacheFile, [string[]]@($RepoDir, 'cached-branch'), $Utf8NoBom)
    $run = Invoke-Renderer $Engine $homeDir (Get-NormalInput $RepoDir $session)
    Show-Run 'git 캐시가 5초 이내 -> 캐시 값 사용' $run
    $checks = New-Object System.Collections.Generic.List[object]
    Add-BasicChecks $checks $run
    Add-Check $checks ($run.Lines[0].Contains($G.Branch + ' cached-branch')) '캐시에 적힌 브랜치 표시' $run.Lines[0]
    Write-Checks $checks

    # 여기부터는 git 을 실제로 실행하는 검사다.
    # git 이 렌더러의 제한 시간(2초)을 넘기면 브랜치 없이 그리는 것이 정상 동작인데,
    # PC 에 따라 새로 만든 저장소의 첫 호출이 몇 초씩 걸리기도 한다(백신 검사 등).
    # 그래서 기대한 브랜치가 나올 때까지 최대 3번 실행하고, 다시 실행했으면 제목에 표시한다.
    #   CacheDir / CacheAge : 실행 전에 만들어 둘 캐시(폴더, 몇 초 전 것인지). CacheDir 가 비면 캐시 없음.
    $gitCases = @(
        @{ Title = '첫 커밋 전 저장소 -> 브랜치 trunk'; Dir = $UnbornDir; Wanted = 'trunk'; CacheDir = ''; CacheAge = 0 },
        @{ Title = 'git 캐시가 60초 전 -> git 다시 실행'; Dir = $RepoDir; Wanted = 'master'; CacheDir = $RepoDir; CacheAge = 60 },
        @{ Title = 'git 캐시가 다른 폴더의 것 -> 캐시 무시'; Dir = $RepoDir; Wanted = 'master'; CacheDir = $UnbornDir; CacheAge = 0 }
    )
    foreach ($case in $gitCases) {
        $inputBytes = Get-NormalInput $case.Dir $session
        $run = $null
        $attempt = 0
        do {
            $attempt++
            # 시도할 때마다 캐시를 이 검사가 원하는 상태로 되돌린다.
            if ([System.IO.File]::Exists($cacheFile)) { [System.IO.File]::Delete($cacheFile) }
            if ($case.CacheDir.Length -gt 0) {
                [System.IO.File]::WriteAllLines($cacheFile, [string[]]@($case.CacheDir, 'cached-branch'), $Utf8NoBom)
                [System.IO.File]::SetLastWriteTimeUtc($cacheFile, [DateTime]::UtcNow.AddSeconds(-1 * $case.CacheAge))
            }
            $run = Invoke-Renderer $Engine $homeDir $inputBytes
        } while ($attempt -lt 3 -and -not $run.Lines[0].Contains($G.Branch + ' ' + $case.Wanted))

        $title = $case.Title
        if ($attempt -gt 1) { $title = $title + '  [git 이 느려 ' + $attempt + '번째 실행에서 확인]' }
        Show-Run $title $run
        $checks = New-Object System.Collections.Generic.List[object]
        Add-BasicChecks $checks $run
        Add-Check $checks ($run.Lines[0].Contains($G.Branch + ' ' + $case.Wanted)) ('브랜치 ' + $case.Wanted + ' 표시') $run.Lines[0]
        $cacheLines = [string[]]@()
        if ([System.IO.File]::Exists($cacheFile)) { $cacheLines = [string[]][System.IO.File]::ReadAllLines($cacheFile, $Utf8NoBom) }
        Add-Check $checks ($cacheLines.Count -eq 2 -and $cacheLines[0] -eq $case.Dir -and $cacheLines[1] -eq $case.Wanted) '캐시 파일 갱신' ($cacheLines -join ' / ')
        Add-CleanLogCheck $checks $run
        Write-Checks $checks
    }
}

# ============================================================================
# [8] 설치 / 설정 변경 / 제거 (scripts/install.ps1)
# ============================================================================
# 가짜 홈 폴더에 install.ps1 을 실행해 settings.json / 개인 설정 / 복사한 파일을 본다. 실제 ~/.claude 는 건드리지 않는다.
# install.ps1 은 설치 중에 렌더러를 한 번 실행해 보므로(시험 실행) 한 번에 3~5초 걸린다.

function New-InstallHome {
    # 설치 검사용 가짜 홈. ~/.claude.json(가짜 계정)을 넣고, -Settings 를 주면 ~/.claude/settings.json 도 만든다.
    param([string]$Name, [string]$Settings)
    $dir = Join-Path $Sandbox ('install-' + $Name)
    [void][System.IO.Directory]::CreateDirectory((Join-Path $dir '.claude'))
    [System.IO.File]::WriteAllText((Join-Path $dir '.claude.json'), $AccountJson, $Utf8NoBom)
    if ($PSBoundParameters.ContainsKey('Settings')) {
        [System.IO.File]::WriteAllText((Join-Path (Join-Path $dir '.claude') 'settings.json'), $Settings, $Utf8NoBom)
    }
    return $dir
}

function Invoke-Install {
    # install.ps1 을 가짜 홈으로 한 번 실행한다. $ArgText 는 -HomeDir 뒤에 붙일 인자, $InputBytes 는 터미널 질문에 줄 답.
    # $Installer 를 주면 저장소의 install.ps1 대신 그 파일을 실행한다(가짜 플러그인 폴더로 업데이트를 시험할 때).
    # (PowerShell 변수 이름은 대소문자를 가리지 않으므로 아래 $installPath 와 다른 이름이어야 한다)
    param($Engine, [string]$HomeDir, [string]$ArgText, [byte[]]$InputBytes = [byte[]]::new(0), [string]$Installer = '')
    $installPath = Join-Path (Join-Path $RepoRoot 'scripts') 'install.ps1'
    if ($Installer.Length -gt 0) { $installPath = $Installer }
    $arguments = '-NoProfile -File "' + $installPath + '" -HomeDir "' + $HomeDir + '" ' + $ArgText
    if ($IsWin) { $arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $installPath + '" -HomeDir "' + $HomeDir + '" ' + $ArgText }
    $run = Invoke-Process -Exe $Engine.Exe -Arguments $arguments -InputBytes $InputBytes `
        -Environment @{ TEMP = $TmpDir; TMP = $TmpDir; TMPDIR = $TmpDir } -RemoveEnvironment @('CLAUDE_SL_MODE', 'CLAUDE_SL_DUMP', 'COLUMNS')
    return [pscustomobject]@{ ExitCode = $run.ExitCode; Ms = $run.Ms; Text = $Utf8NoBom.GetString($run.Bytes) + $run.Stderr }
}

function Get-InstallState {
    # 가짜 홈의 설치 상태를 한 번에 읽는다. 파일이 없으면 해당 값은 $null.
    param([string]$HomeDir)
    $claudeDir = Join-Path $HomeDir '.claude'
    $dataDir = Join-Path $claudeDir $AppName
    $state = @{
        SettingsPath = Join-Path $claudeDir 'settings.json'
        PersonalPath = Join-Path $claudeDir ($AppName + '.json')
        PreviousPath = Join-Path $dataDir 'previous-statusline.json'
        VersionPath  = Join-Path $dataDir 'version.txt'
        DataDir      = $dataDir
        SettingsBytes = $null; Settings = $null; Personal = $null; Previous = $null; Version = $null
        Backups      = @(Get-ChildItem -LiteralPath $claudeDir -Filter 'settings.json.bak-*' -File | Sort-Object Name)
    }
    if ([System.IO.File]::Exists($state.SettingsPath)) {
        $state.SettingsBytes = [System.IO.File]::ReadAllBytes($state.SettingsPath)
        try { $state.Settings = ConvertFrom-Json -InputObject ($Utf8NoBom.GetString($state.SettingsBytes)) } catch { $state.Settings = 'BROKEN' }
    }
    if ([System.IO.File]::Exists($state.PersonalPath)) { $state.Personal = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($state.PersonalPath, $Utf8NoBom)) }
    if ([System.IO.File]::Exists($state.PreviousPath)) { $state.Previous = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($state.PreviousPath, $Utf8NoBom)) }
    if ([System.IO.File]::Exists($state.VersionPath)) { $state.Version = [System.IO.File]::ReadAllText($state.VersionPath, $Utf8NoBom) }
    return $state
}

# 설치 때 고정 경로로 복사하는 파일(저장소 기준 상대 경로)
$InstalledFiles = @('statusline.ps1', 'config.default.json', 'palettes/latte.json', 'palettes/frappe.json', 'palettes/macchiato.json', 'palettes/mocha.json')

function Test-CopiedFiles {
    # 고정 경로의 파일이 저장소의 원본과 바이트 단위로 같은지
    param([string]$DataDir)
    foreach ($relative in $InstalledFiles) {
        $target = Join-Path $DataDir $relative
        if (-not [System.IO.File]::Exists($target)) { return $false }
        if (-not (Test-SameBytes ([System.IO.File]::ReadAllBytes($target)) ([System.IO.File]::ReadAllBytes((Join-Path $RepoRoot $relative))))) { return $false }
    }
    return $true
}

function Get-RepoVersion {
    # 저장소 .claude-plugin/plugin.json 의 version (version.txt 와 비교할 값)
    $text = [System.IO.File]::ReadAllText((Join-Path (Join-Path $RepoRoot '.claude-plugin') 'plugin.json'), $Utf8NoBom)
    return [string](ConvertFrom-Json -InputObject $text).version
}

function New-FakePlugin {
    # 업데이트 시험용 가짜 플러그인 폴더: 저장소의 설치에 필요한 파일을 복사하고 버전을 $Version 으로 바꾼다.
    # $RendererText 를 주면 statusline.ps1 을 그 내용으로 바꾼다(시험 실행이 실패하는 새 버전 흉내).
    # 돌려주는 값은 그 폴더의 scripts/install.ps1 경로.
    param([string]$Name, [string]$Version, [string]$RendererText = '')
    $root = Join-Path $Sandbox ('plugin-' + $Name)
    foreach ($dir in @('scripts', 'samples', 'palettes', '.claude-plugin')) { [void][System.IO.Directory]::CreateDirectory((Join-Path $root $dir)) }
    foreach ($relative in @($InstalledFiles + @('scripts/install.ps1', 'samples/normal.json'))) {
        [System.IO.File]::Copy((Join-Path $RepoRoot $relative), (Join-Path $root $relative), $true)
    }
    [System.IO.File]::WriteAllText((Join-Path (Join-Path $root '.claude-plugin') 'plugin.json'), ('{ "name": "' + $AppName + '", "version": "' + $Version + '" }'), $Utf8NoBom)
    if ($RendererText.Length -gt 0) {
        [System.IO.File]::WriteAllText((Join-Path $root 'statusline.ps1'), $RendererText, $Utf8NoBom)
    }
    return (Join-Path (Join-Path $root 'scripts') 'install.ps1')
}

function Get-JsonWithout {
    # 객체에서 키 하나를 뺀 나머지를 비교용 한 줄 JSON 으로 만든다(statusLine 말고는 그대로인지 볼 때).
    param($Object, [string]$Name)
    $copy = [ordered]@{}
    foreach ($property in $Object.PSObject.Properties) { if ($property.Name -ne $Name) { $copy[$property.Name] = $property.Value } }
    return (ConvertTo-Json -InputObject $copy -Depth 20 -Compress)
}

function Test-SameBytes {
    param([byte[]]$First, [byte[]]$Second)
    if ($null -eq $First -or $null -eq $Second) { return ($null -eq $First -and $null -eq $Second) }
    return ([System.Convert]::ToBase64String($First) -ceq [System.Convert]::ToBase64String($Second))
}

function Test-Install {
    param($Engine)
    $script:EngineLabel = $Engine.Label
    Write-Section ('[8] 설치 / 설정 변경 / 제거  <' + $Engine.Label + '>')

    # 다른 설정이 그대로 남는지 보려고 까다로운 값을 넣어 둔 settings.json:
    # 한글과 이스케이프할 글자, 소수(1.50 의 끝자리 0), 큰 정수, 지수, 빈 객체 / 빈 배열 / 중첩 배열, 날짜처럼 생긴 문자열
    $oldCommand = 'powershell -NoProfile -File "C:/old/statusline.ps1"'
    $original = @'
{
  "theme": "dark",
  "permissions": { "allow": ["Bash(git status)", "Read"], "deny": [] },
  "env": { "GREETING": "안녕 <x> & \"y\" \\ z", "RATIO": 1.50, "BIG": 12345678901, "NEG": -2, "SCI": 1.5e-7 },
  "statusLine": { "type": "command", "command": "powershell -NoProfile -File \"C:/old/statusline.ps1\"", "padding": 1 },
  "empty": {},
  "list": [[1, 2], [], [{ "a": null, "b": true }]],
  "ts": "2026-12-04T10:00:00Z"
}
'@
    $originalObject = ConvertFrom-Json -InputObject $original
    $originalRest = Get-JsonWithout $originalObject 'statusLine'
    $originalOrder = (@($originalObject.PSObject.Properties | ForEach-Object { $_.Name }) -join ',')

    # --- 설치: 기존 상태줄이 있는 settings.json ----------------------------------
    $homeDir = New-InstallHome 'main' -Settings $original
    $originalBytes = [System.IO.File]::ReadAllBytes((Join-Path (Join-Path $homeDir '.claude') 'settings.json'))
    $run = Invoke-Install $Engine $homeDir '-Mode full -Hide "email, cache" -Theme latte'
    Show-Run '설치: -Mode full -Hide "email, cache" -Theme latte (기존 상태줄 있음)' $run
    $state = Get-InstallState $homeDir
    $installed = (Join-Path $state.DataDir 'statusline.ps1').Replace('\', '/')
    $wantedCommand = 'pwsh -NoProfile -File "' + $installed + '"'
    if ($IsWin) { $wantedCommand = 'powershell -NoProfile -ExecutionPolicy Bypass -File "' + $installed + '"' }
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0) 'exit 0' $run.Text
    $line = $null
    if ($state.Settings -isnot [string] -and $null -ne $state.Settings) { $line = $state.Settings.statusLine }
    Add-Check $checks ($null -ne $line -and $line.type -eq 'command' -and $line.command -eq $wantedCommand -and $line.refreshInterval -eq 60) 'statusLine 이 설치된 렌더러를 가리킴 (refreshInterval 60)' ($Utf8NoBom.GetString([byte[]]$state.SettingsBytes))
    Add-Check $checks ($null -ne $line -and (Get-JsonWithout $state.Settings 'statusLine') -ceq $originalRest) 'statusLine 말고는 값이 그대로' ($Utf8NoBom.GetString([byte[]]$state.SettingsBytes))
    Add-Check $checks ($null -ne $line -and (@($state.Settings.PSObject.Properties | ForEach-Object { $_.Name }) -join ',') -ceq $originalOrder) '키 순서 그대로'
    Add-Check $checks ($state.SettingsBytes.Length -gt 0 -and $state.SettingsBytes[0] -ne 0xEF -and -not ($state.SettingsBytes -contains 13)) 'settings.json 은 BOM 없는 UTF-8 + LF'
    Add-Check $checks ($state.Backups.Count -eq 1 -and (Test-SameBytes ([System.IO.File]::ReadAllBytes($state.Backups[0].FullName)) $originalBytes)) '백업 = 설치 전 settings.json' ('백업 ' + $state.Backups.Count + '개')
    Add-Check $checks ($null -ne $state.Previous -and $state.Previous.command -eq $oldCommand -and $state.Previous.padding -eq 1) '기존 statusLine 을 previous-statusline.json 에 저장'
    Add-Check $checks ($null -ne $state.Personal -and $state.Personal.mode -eq 'full' -and $state.Personal.theme -eq 'latte' -and (@($state.Personal.hide) -join ',') -eq 'email,cache') '개인 설정 mode / theme / hide' ([System.IO.File]::ReadAllText($state.PersonalPath))
    Add-Check $checks (Test-CopiedFiles $state.DataDir) '렌더러 / config.default.json / palettes 4개를 고정 경로로 복사 (원본과 같음)'
    Add-Check $checks ($state.Version -eq ((Get-RepoVersion) + "`n")) ('version.txt = plugin.json 의 version (' + (Get-RepoVersion) + ')') ([string]$state.Version)
    Add-Check $checks ($run.Text.Contains('Test run passed') -and $run.Text.Contains($G.Folder)) '시험 실행 통과 + 미리보기 출력'
    Write-Checks $checks

    # --- 설정만 변경 (mode 명령) ---------------------------------------------------
    $before = Get-InstallState $homeDir
    $run = Invoke-Install $Engine $homeDir '-ConfigOnly -Mode COMPACT'
    Show-Run '설정만 변경: -ConfigOnly -Mode COMPACT' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0) 'exit 0' $run.Text
    Add-Check $checks ($state.Personal.mode -eq 'compact' -and $state.Personal.theme -eq 'latte' -and (@($state.Personal.hide) -join ',') -eq 'email,cache') 'mode 만 compact 로 (theme / hide 유지)' ([System.IO.File]::ReadAllText($state.PersonalPath))
    Add-Check $checks (Test-SameBytes $state.SettingsBytes $before.SettingsBytes) 'settings.json 그대로'
    Add-Check $checks ($state.Backups.Count -eq 1) '백업을 새로 만들지 않음'
    Write-Checks $checks

    # --- 업데이트: version.txt 가 없는 예전 설치 + 손상된 파일 -> 새로 복사, 개인 설정 / settings.json 그대로 ---
    $repoVersion = Get-RepoVersion
    [System.IO.File]::WriteAllText((Join-Path (Join-Path $state.DataDir 'palettes') 'mocha.json'), '{}', $Utf8NoBom)
    [System.IO.File]::Delete($state.VersionPath)
    $before = Get-InstallState $homeDir
    $personalBefore = [System.IO.File]::ReadAllBytes($before.PersonalPath)
    $run = Invoke-Install $Engine $homeDir '-Update'
    Show-Run '업데이트: -Update (version.txt 없음, palettes/mocha.json 손상)' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0) 'exit 0' $run.Text
    Add-Check $checks ($run.Text.Contains('Version: unknown -> ' + $repoVersion)) ('Version: unknown -> ' + $repoVersion)
    Add-Check $checks (Test-SameBytes ([System.IO.File]::ReadAllBytes($state.PersonalPath)) $personalBefore) '개인 설정 그대로 (mode / theme / hide 를 묻지도 바꾸지도 않음)'
    Add-Check $checks ((Test-SameBytes $state.SettingsBytes $before.SettingsBytes) -and $state.Backups.Count -eq 1 -and $run.Text.Contains('statusLine is already up to date')) 'statusLine 이 같으면 settings.json 그대로, 백업 없음'
    Add-Check $checks (Test-CopiedFiles $state.DataDir) '고정 경로의 파일을 원본으로 다시 복사 (손상된 파일 복구)'
    Add-Check $checks ($state.Version -eq ($repoVersion + "`n")) 'version.txt 를 다시 씀' ([string]$state.Version)
    Add-Check $checks ($run.Text.Contains('Test run passed') -and $run.Text.Contains($G.Folder)) '시험 실행 통과 + 미리보기 출력'
    Add-Check $checks (@(Get-ChildItem -LiteralPath $TmpDir -Filter ($AppName + '-update-*') -Directory).Count -eq 0) '시험 실행용 임시 폴더를 지움'
    Write-Checks $checks

    # --- 업데이트: 같은 버전 -> 알려 주고 그래도 다시 복사 ------------------------------
    $run = Invoke-Install $Engine $homeDir '-Update'
    Show-Run '업데이트: 같은 버전으로 한 번 더' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0 -and $run.Text.Contains('Already up to date (version ' + $repoVersion + ')')) ('exit 0 + Already up to date (version ' + $repoVersion + ')') $run.Text
    Add-Check $checks ($state.Backups.Count -eq 1) '백업을 새로 만들지 않음'
    Write-Checks $checks

    # --- 업데이트: 새 버전의 렌더러가 시험 실행에서 실패 -> 설치된 것은 그대로 ---------------------
    $brokenInstaller = New-FakePlugin 'broken' '9.9.9' "exit 1`r`n"
    $before = Get-InstallState $homeDir
    $personalBefore = [System.IO.File]::ReadAllBytes($before.PersonalPath)
    $run = Invoke-Install $Engine $homeDir '-Update' -Installer $brokenInstaller
    Show-Run '업데이트: 새 버전(9.9.9) 렌더러가 실패 -> 중단' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 1 -and $run.Text.Contains('ERROR: The new renderer failed its test run')) 'exit 1 + ERROR: The new renderer failed its test run' $run.Text
    Add-Check $checks ((Test-CopiedFiles $state.DataDir) -and $state.Version -eq ($repoVersion + "`n")) ('설치된 렌더러와 version.txt 그대로 (' + $repoVersion + ')') ([string]$state.Version)
    Add-Check $checks ((Test-SameBytes $state.SettingsBytes $before.SettingsBytes) -and (Test-SameBytes ([System.IO.File]::ReadAllBytes($state.PersonalPath)) $personalBefore) -and $state.Backups.Count -eq 1) 'settings.json / 개인 설정 그대로, 백업 없음'
    Add-Check $checks (@(Get-ChildItem -LiteralPath $TmpDir -Filter ($AppName + '-update-*') -Directory).Count -eq 0) '실패해도 임시 폴더를 지움'
    Write-Checks $checks

    # --- 업데이트: 새 버전(9.9.9) 으로 -------------------------------------------------
    $newInstaller = New-FakePlugin 'new' '9.9.9'
    $run = Invoke-Install $Engine $homeDir '-Update' -Installer $newInstaller
    Show-Run '업데이트: 새 버전(9.9.9) 플러그인 폴더에서' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0 -and $run.Text.Contains('Version: ' + $repoVersion + ' -> 9.9.9')) ('exit 0 + Version: ' + $repoVersion + ' -> 9.9.9') $run.Text
    Add-Check $checks ($state.Version -eq "9.9.9`n") 'version.txt = 9.9.9' ([string]$state.Version)
    Write-Checks $checks

    # --- 잘못된 인자: 아무것도 바꾸지 않는다 -------------------------------------------
    $wrongCases = @(
        @{ Title = '업데이트 + 설정 변경: -Update -Mode full'; Args = '-Update -Mode full'; Text = '-Update cannot be used with' },
        @{ Title = '업데이트 + 설정만 변경: -Update -ConfigOnly'; Args = '-Update -ConfigOnly'; Text = '-Update cannot be used with' },
        @{ Title = '모르는 모드: -Mode wide'; Args = '-Mode wide'; Text = 'Unknown mode' },
        @{ Title = '숨길 수 없는 항목: -ConfigOnly -Hide "folder,bogus"'; Args = '-ConfigOnly -Hide "folder,bogus"'; Text = 'Unknown items to hide: folder, bogus' },
        @{ Title = '모르는 테마: -ConfigOnly -Theme dracula'; Args = '-ConfigOnly -Theme dracula'; Text = 'Unknown theme' },
        @{ Title = '바꿀 것 없음: -ConfigOnly'; Args = '-ConfigOnly'; Text = 'Nothing to change' }
    )
    foreach ($case in $wrongCases) {
        $before = Get-InstallState $homeDir
        $personalBefore = [System.IO.File]::ReadAllBytes($before.PersonalPath)
        $run = Invoke-Install $Engine $homeDir $case.Args
        Show-Run $case.Title $run
        $state = Get-InstallState $homeDir
        $checks = New-Object System.Collections.Generic.List[object]
        Add-Check $checks ($run.ExitCode -eq 1 -and $run.Text.Contains('ERROR: ' + $case.Text)) ('exit 1 + ERROR: ' + $case.Text) $run.Text
        Add-Check $checks ((Test-SameBytes $state.SettingsBytes $before.SettingsBytes) -and (Test-SameBytes ([System.IO.File]::ReadAllBytes($state.PersonalPath)) $personalBefore)) 'settings.json / 개인 설정 그대로'
        Write-Checks $checks
    }

    # --- 제거: 기존 상태줄로 되돌린다 ----------------------------------------------
    $run = Invoke-Install $Engine $homeDir '-Uninstall'
    Show-Run '제거: -Uninstall (기존 상태줄로 복원)' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0) 'exit 0' $run.Text
    $line = $null
    if ($state.Settings -isnot [string] -and $null -ne $state.Settings) { $line = $state.Settings.statusLine }
    Add-Check $checks ($null -ne $line -and $line.command -eq $oldCommand -and $line.padding -eq 1) '기존 statusLine 복원' ($Utf8NoBom.GetString([byte[]]$state.SettingsBytes))
    Add-Check $checks ($null -ne $line -and (Get-JsonWithout $state.Settings 'statusLine') -ceq $originalRest) 'statusLine 말고는 값이 그대로'
    Add-Check $checks ((-not [System.IO.File]::Exists($state.PersonalPath)) -and (-not [System.IO.Directory]::Exists($state.DataDir))) '개인 설정 파일과 설치 폴더 삭제'
    Add-Check $checks ($state.Backups.Count -eq 2) '백업은 남김 (설치 1 + 제거 1)' ('백업 ' + $state.Backups.Count + '개')
    Write-Checks $checks

    # --- settings.json 이 깨져 있음: 아무것도 만들지 않고 멈춘다 ------------------------
    $homeDir = New-InstallHome 'broken' -Settings '{ "theme": '
    $before = Get-InstallState $homeDir
    $run = Invoke-Install $Engine $homeDir '-Mode default'
    Show-Run 'settings.json 깨짐 -> 설치 중단' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 1 -and $run.Text.Contains('ERROR: settings.json is not valid JSON')) 'exit 1 + ERROR: settings.json is not valid JSON' $run.Text
    Add-Check $checks (Test-SameBytes $state.SettingsBytes $before.SettingsBytes) 'settings.json 그대로'
    Add-Check $checks ((-not [System.IO.File]::Exists($state.PersonalPath)) -and (-not [System.IO.Directory]::Exists($state.DataDir)) -and $state.Backups.Count -eq 0) '개인 설정 / 설치 폴더 / 백업을 만들지 않음'
    Write-Checks $checks

    # --- settings.json 없음: 새로 만들고, 제거하면 statusLine 만 빠진다 -------------------
    $homeDir = New-InstallHome 'fresh'
    $run = Invoke-Install $Engine $homeDir '-Mode default -Hide none -Theme auto'
    Show-Run 'settings.json 없음 -> 새로 만듦 (-Hide none)' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0) 'exit 0' $run.Text
    $names = ''
    if ($state.Settings -isnot [string] -and $null -ne $state.Settings) { $names = (@($state.Settings.PSObject.Properties | ForEach-Object { $_.Name }) -join ',') }
    Add-Check $checks ($names -eq 'statusLine' -and $state.Backups.Count -eq 0 -and $null -eq $state.Previous) 'statusLine 만 있는 settings.json (백업 / previous 없음)' ($names)
    Add-Check $checks ($null -ne $state.Personal -and @($state.Personal.hide).Count -eq 0 -and $state.Personal.mode -eq 'default') '개인 설정 hide 는 빈 목록' ([System.IO.File]::ReadAllText($state.PersonalPath))
    Write-Checks $checks

    # --- 업데이트: statusLine 이 새로 만들 값과 다름 -> 백업하고 고친다 ---------------------------
    $settingsText = [System.IO.File]::ReadAllText($state.SettingsPath, $Utf8NoBom)
    [System.IO.File]::WriteAllText($state.SettingsPath, $settingsText.Replace('"refreshInterval": 60', '"refreshInterval": 30'), $Utf8NoBom)
    $before = Get-InstallState $homeDir
    $run = Invoke-Install $Engine $homeDir '-Update'
    Show-Run '업데이트: statusLine 의 refreshInterval 이 30 -> 60 으로 고침' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0 -and $run.Text.Contains('Updated statusLine')) 'exit 0 + Updated statusLine' $run.Text
    $line = $null
    if ($state.Settings -isnot [string] -and $null -ne $state.Settings) { $line = $state.Settings.statusLine }
    Add-Check $checks ($null -ne $before.Settings -and $before.Settings.statusLine.refreshInterval -eq 30 -and $null -ne $line -and $line.refreshInterval -eq 60) 'refreshInterval 30 -> 60' ($Utf8NoBom.GetString([byte[]]$state.SettingsBytes))
    Add-Check $checks ($state.Backups.Count -eq 1 -and (Test-SameBytes ([System.IO.File]::ReadAllBytes($state.Backups[0].FullName)) $before.SettingsBytes)) '백업 = 업데이트 전 settings.json' ('백업 ' + $state.Backups.Count + '개')
    Write-Checks $checks

    $run = Invoke-Install $Engine $homeDir '-Uninstall'
    Show-Run '제거: 복원할 상태줄이 없음 -> statusLine 삭제' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0) 'exit 0' $run.Text
    $names = 'BROKEN'
    if ($state.Settings -isnot [string] -and $null -ne $state.Settings) { $names = (@($state.Settings.PSObject.Properties | ForEach-Object { $_.Name }) -join ',') }
    Add-Check $checks ($names -eq '') 'settings.json 이 빈 객체' ($Utf8NoBom.GetString([byte[]]$state.SettingsBytes))
    Write-Checks $checks

    # --- 다른 상태줄을 쓰는 중에 제거: settings.json 을 건드리지 않는다 ---------------------
    $homeDir = New-InstallHome 'other' -Settings ('{ "statusLine": { "type": "command", "command": "' + $oldCommand.Replace('"', '\"') + '" } }')
    $before = Get-InstallState $homeDir
    $run = Invoke-Install $Engine $homeDir '-Uninstall'
    Show-Run '제거: statusLine 이 다른 상태줄 -> settings.json 그대로' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0 -and $run.Text.Contains('left unchanged')) 'exit 0 + left unchanged' $run.Text
    Add-Check $checks ((Test-SameBytes $state.SettingsBytes $before.SettingsBytes) -and $state.Backups.Count -eq 0) 'settings.json 그대로, 백업 없음'
    Write-Checks $checks

    # --- 다른 상태줄을 쓰는 중에 업데이트: 설치 안 됨 -> 아무것도 바꾸지 않는다 -----------------------
    $run = Invoke-Install $Engine $homeDir '-Update'
    Show-Run '업데이트: statusLine 이 다른 상태줄 (설치 안 됨) -> 중단' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 1 -and $run.Text.Contains('ERROR: ' + $AppName + ' is not installed')) ('exit 1 + ERROR: ' + $AppName + ' is not installed') $run.Text
    Add-Check $checks ((Test-SameBytes $state.SettingsBytes $before.SettingsBytes) -and $state.Backups.Count -eq 0 -and -not [System.IO.Directory]::Exists($state.DataDir)) 'settings.json 그대로, 백업 / 설치 폴더를 만들지 않음'
    Write-Checks $checks

    # --- 터미널 질문 (인자 없이 실행): 답을 stdin 으로 넣는다 ----------------------------
    $homeDir = New-InstallHome 'interactive' -Settings '{}'
    $answers = $Utf8NoBom.GetBytes("3`nemail, cache`nmocha`n")
    $run = Invoke-Install $Engine $homeDir '' $answers
    Show-Run '인자 없이 실행 -> 질문에 3 / email, cache / mocha 로 답함' $run
    $state = Get-InstallState $homeDir
    $checks = New-Object System.Collections.Generic.List[object]
    Add-Check $checks ($run.ExitCode -eq 0) 'exit 0' $run.Text
    Add-Check $checks ($null -ne $state.Personal -and $state.Personal.mode -eq 'full' -and $state.Personal.theme -eq 'mocha' -and (@($state.Personal.hide) -join ',') -eq 'email,cache') '답한 대로 개인 설정' ($run.Text)
    Write-Checks $checks
}

# ============================================================================
# 실행
# ============================================================================

$oldOutputEncoding = [Console]::OutputEncoding
$oldInputEncoding = [Console]::InputEncoding
$startedAt = [DateTime]::Now
$Sandbox = Join-Path ([System.IO.Path]::GetTempPath()) ('jcs-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$TmpDir = Join-Path $Sandbox 'tmp'
$RepoDir = Join-Path (Join-Path $Sandbox 'repo') 'abc'        # 커밋이 있는 저장소 (브랜치 master)
$UnbornDir = Join-Path (Join-Path $Sandbox 'unborn') 'abc'    # 첫 커밋 전인 저장소 (브랜치 trunk)
$PlainDir = Join-Path (Join-Path $Sandbox 'plain') 'abc'      # git 저장소가 아닌 폴더
$NormalCacheFile = Join-Path $TmpDir ($AppName + '-git-' + $NormalSession + '.txt')   # 기본 샘플의 git 캐시 파일
$HasGit = $false
$exitCode = 1

try {
    # 이모지가 깨지지 않게 이 스크립트의 화면 출력도 UTF-8 로 맞춘다(끝나면 되돌린다).
    try { [Console]::OutputEncoding = $Utf8NoBom } catch { }
    # 자식 프로세스의 stdin 에 BOM 이 끼어들지 않게 한다(Invoke-Process 의 주석 참고. 끝나면 되돌린다).
    try { [Console]::InputEncoding = $Utf8NoBom } catch { }

    Write-Host 'jin-claude-statusline 샘플 테스트'
    Write-Host ('  스크립트 : ' + $ScriptPath)

    # --- 엔진 찾기 --------------------------------------------------------
    $engines = New-Object System.Collections.Generic.List[object]
    $candidates = @(
        @{ Name = 'powershell'; Title = 'Windows PowerShell 5.1' },
        @{ Name = 'pwsh'; Title = 'PowerShell 7' }
    )
    $skipped = New-Object System.Collections.Generic.List[string]
    foreach ($candidate in $candidates) {
        if ($candidate.Name -eq 'powershell' -and -not $IsWin) { continue }   # 5.1 은 Windows 에만 있다
        $command = Get-Command $candidate.Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -eq $command) {
            $skipped.Add($candidate.Title)
            Write-Host ('  엔진     : ' + $candidate.Title + ' (' + $candidate.Name + ') - 이 PC 에 없어 건너뜀') -ForegroundColor Yellow
            continue
        }
        $probe = Invoke-Process -Exe $command.Source -Arguments '-NoProfile -Command "$PSVersionTable.PSVersion.ToString()"'
        $version = $Utf8NoBom.GetString($probe.Bytes).Trim()
        $engines.Add([pscustomobject]@{ Exe = $command.Source; Label = ($candidate.Name + ' ' + $version) })
        Write-Host ('  엔진     : ' + $candidate.Title + ' (' + $candidate.Name + ' ' + $version + ')')
    }
    if ($engines.Count -eq 0) { throw 'PowerShell 엔진을 찾지 못했습니다.' }

    # --- 임시 폴더와 git 저장소 --------------------------------------------
    foreach ($dir in @($TmpDir, $RepoDir, $UnbornDir, $PlainDir)) { [void][System.IO.Directory]::CreateDirectory($dir) }
    $gitCommand = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $gitCommand) {
        $HasGit = $true
        New-GitRepo $RepoDir 'master' -Commit
        New-GitRepo $UnbornDir 'trunk'
        Write-Host ('  git      : ' + [string](& git --version))
    } else {
        Write-Host '  git      : 없음 (브랜치 검사는 건너뜀)' -ForegroundColor Yellow
    }
    Write-Host ('  고정 시각: ' + $NowLocal.ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) + ' (로컬) -> ' + $DateText)

    # --- [1] 파일 형식 -----------------------------------------------------
    Write-Section '[1] 파일 형식'
    Test-ScriptFile $ScriptPath 'statusline.ps1'
    Test-ScriptFile (Join-Path (Join-Path $RepoRoot 'scripts') 'install.ps1') 'scripts/install.ps1'
    Test-ScriptFile $PSCommandPath 'tests/run-samples.ps1' -AllowHangul
    Test-ScriptFile (Join-Path $PSScriptRoot 'simulate-install.ps1') 'tests/simulate-install.ps1' -AllowHangul
    Test-DataFiles
    Test-PluginFiles
    Test-ThemeFiles

    # --- [2]~[6] 엔진별 ---------------------------------------------------
    $timingLines = New-Object System.Collections.Generic.List[string]
    foreach ($engine in $engines) {
        $script:Timings.Clear()
        Test-Engine $engine
        $measure = $script:Timings | Measure-Object -Minimum -Maximum -Average   # [8] 은 렌더러를 직접 실행하지 않으므로 [2]~[7] 의 시간만 잰다
        Test-Install $engine
        $timingLines.Add(('  ' + $engine.Label + ' : ' + $measure.Count + '회 실행, 평균 ' + [long]$measure.Average + ' ms (최소 ' + [long]$measure.Minimum + ', 최대 ' + [long]$measure.Maximum + ')'))
    }

    # --- 요약 --------------------------------------------------------------
    Write-Section '요약'
    Write-Host '  렌더러 실행 시간 (PowerShell 기동 포함)'
    foreach ($line in $timingLines) { Write-Host ('  ' + $line) }
    foreach ($title in $skipped) { Write-Host ('  검사하지 못한 엔진: ' + $title) -ForegroundColor Yellow }
    $seconds = [long]([DateTime]::Now - $startedAt).TotalSeconds
    $summary = '  통과 ' + $script:PassCount + ' / 실패 ' + $script:FailCount + '  (' + $seconds + '초)'
    if ($script:FailCount -eq 0) {
        Write-Host $summary -ForegroundColor Green
        $exitCode = 0
    } else {
        Write-Host $summary -ForegroundColor Red
        foreach ($failure in $script:Failures) { Write-Host ('    - ' + $failure) -ForegroundColor Red }
    }
} catch {
    Write-Host ('테스트 스크립트 자체가 실패했습니다: ' + [string]$_.Exception.Message) -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    $exitCode = 1
} finally {
    if ($Keep) {
        Write-Host ('  임시 폴더를 남겨 둡니다: ' + $Sandbox)
    } elseif ([System.IO.Directory]::Exists($Sandbox)) {
        try { Remove-Item -LiteralPath $Sandbox -Recurse -Force } catch { Write-Host ('  임시 폴더를 지우지 못했습니다: ' + $Sandbox) -ForegroundColor Yellow }
    }
    try { [Console]::OutputEncoding = $oldOutputEncoding } catch { }
    try { [Console]::InputEncoding = $oldInputEncoding } catch { }
}
exit $exitCode
