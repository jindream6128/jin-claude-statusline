<#
.SYNOPSIS
    jin-claude-statusline 을 설치 / 설정 변경 / 제거한다.

.DESCRIPTION
    설치 (인자 없이 실행하면 터미널에서 모드 / 숨길 항목 / 테마를 묻는다):
      1. 인자와 기존 파일(개인 설정, settings.json)을 먼저 모두 검사한다. 하나라도 잘못됐으면 아무것도 바꾸지 않고 멈춘다.
      2. 개인 설정 ~/.claude/jin-claude-statusline.json 에 mode / theme / hide 를 쓴다(적혀 있던 다른 키는 그대로 둔다).
      3. 렌더러(statusline.ps1), config.default.json, palettes/ 를 고정 경로 ~/.claude/jin-claude-statusline/ 로 복사한다.
         플러그인 설치 폴더는 버전마다 바뀌므로, settings.json 은 이 고정 경로를 가리키게 한다.
      4. 복사한 렌더러를 samples/normal.json 으로 한 번 실행해 본다. 실패하면 settings.json 은 건드리지 않고 멈춘다.
      5. settings.json 을 settings.json.bak-<시각> 으로 백업한 뒤 statusLine 만 바꾼다. 다른 키는 순서까지 그대로 둔다.
         원래 있던 statusLine(다른 상태줄)은 ~/.claude/jin-claude-statusline/previous-statusline.json 에 저장해 두고,
         제거할 때 되돌린다.
      6. 설치된 렌더러가 그린 미리보기를 보여준다.

    -ConfigOnly : 개인 설정의 mode / theme / hide 만 바꾸고 미리보기를 보여준다(복사, settings.json 은 그대로).
                  /jin-claude-statusline:mode, :theme 명령이 쓴다. 렌더러가 매번 설정을 다시 읽으므로 재시작은 필요 없다.
    -Uninstall  : statusLine 이 이 렌더러를 가리킬 때만 되돌리고(저장해 둔 이전 statusLine 복원, 없으면 키 삭제),
                  개인 설정 파일과 ~/.claude/jin-claude-statusline/ 를 지운다. settings.json 백업 파일은 남긴다.
    -Update     : 이미 설치된 상태줄을 이 폴더(플러그인)의 버전으로 바꾼다. /jin-claude-statusline:update 명령이 쓴다.
                  개인 설정(mode / theme / hide)은 읽지도 쓰지도 않고, 아무것도 묻지 않는다.
                  1. statusLine 이 이 렌더러를 가리키지 않으면(설치 안 됨) 아무것도 바꾸지 않고 멈춘다.
                  2. 새 파일을 임시 폴더에 복사해 시험 실행한다. 실패하면 지금 쓰는 렌더러와 settings.json 은 그대로 둔다.
                  3. 통과하면 고정 경로에 복사하고 version.txt 에 버전을 남긴다.
                  4. statusLine 이 새로 만들 값과 다를 때만 settings.json 을 백업하고 바꾼다.
                  플러그인 업데이트(/plugin) -> /reload-plugins 뒤에 실행해야 새 버전 파일이 이 폴더에 있다.

    설치와 업데이트는 플러그인 버전(.claude-plugin/plugin.json 의 version)을 ~/.claude/jin-claude-statusline/version.txt 에 남긴다.
    업데이트가 "0.1.0 -> 0.2.0" 처럼 무엇이 바뀌는지 보여 주는 데 쓴다.

    이 파일은 UTF-8 BOM + CRLF 로 저장한다. 화면 메시지는 영어(콘솔 코드페이지와 상관없이 깨지지 않게), 주석은 한국어.
    Windows PowerShell 5.1 과 PowerShell 7 양쪽에서 동작한다.

.PARAMETER Mode
    compact / default / full (config.default.json 의 modes 에 있는 이름)

.PARAMETER Hide
    숨길 항목. 'email,cache' 처럼 쉼표로 이어 써도 된다. 'none' 이면 아무것도 숨기지 않는다.

.PARAMETER Theme
    auto / latte / frappe / macchiato / mocha (palettes/*.json 에 있는 이름 + auto)

.PARAMETER HomeDir
    홈 폴더. 기본은 실제 홈($HOME). 시뮬레이션과 테스트에서만 가짜 홈 폴더를 준다.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install.ps1 -Mode default -Hide email,cache -Theme auto
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install.ps1 -ConfigOnly -Mode full
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install.ps1 -Update
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [string]$Mode,
    [string[]]$Hide,
    [string]$Theme,
    [string]$HomeDir,
    [switch]$ConfigOnly,
    [switch]$Update,
    [switch]$Uninstall
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# ============================================================================
# 공통 값
# ============================================================================

$script:AppName     = 'jin-claude-statusline'
$script:RootDir     = Split-Path -Parent $PSScriptRoot           # 저장소(플러그인) 루트: scripts/ 의 부모
$script:Utf8NoBom   = New-Object System.Text.UTF8Encoding($false)
$script:Backslash   = [string][char]92
$script:IsWin       = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
# 숨길 수 없는 항목(PLAN.md: 폴더명 / 모델명 / 컨텍스트는 항상 표시)
$script:AlwaysShown = @('folder', 'model', 'context')
# 설치 때 미리보기 / 시험 실행에 쓰는 입력
$script:SamplePath  = Join-Path (Join-Path $script:RootDir 'samples') 'normal.json'
# 렌더러 시험 실행에서 지우는 환경변수: 이 터미널의 값 때문에 미리보기가 설정과 다르게 나오지 않게 한다.
#   CLAUDE_SL_DUMP(입력 덤프), CLAUDE_SL_MODE(모드 덮어쓰기), COLUMNS(좁은 터미널 줄이기)
$script:PreviewRemoveEnv = @('CLAUDE_SL_DUMP', 'CLAUDE_SL_MODE', 'COLUMNS')

# ============================================================================
# 화면 출력 / 오류
# ============================================================================

function Write-Step {
    # 진행 상황 한 줄. 들여쓰기만 붙인다.
    param([string]$Text)
    Write-Host ('  ' + $Text)
}

function Stop-Install {
    # 설치를 멈춘다. 맨 아래 catch 가 'ERROR: <메시지>' 로 출력하고 exit 1 로 끝낸다.
    param([string]$Message)
    throw (New-Object System.InvalidOperationException($Message))
}

# ============================================================================
# JSON 읽기 / 쓰기
# ============================================================================

function Get-Prop {
    # 객체(ConvertFrom-Json 결과 / 해시테이블)에서 키 값을 꺼낸다. 없으면 $null.
    # StrictMode 에서는 없는 속성을 읽으면 오류라서 이 함수로만 읽는다.
    # return ,$value : 배열 값이 파이프라인에서 풀려 원소 하나짜리가 스칼라로 바뀌는 것을 막는다.
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return ,$Object[$Name] }
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return ,$property.Value
}

function Set-Prop {
    # ConvertFrom-Json 결과 객체에 키를 넣는다. 이미 있으면 값만 바꿔 자리(순서)를 유지하고, 없으면 맨 뒤에 붙인다.
    param($Object, [string]$Name, $Value)
    $property = $Object.PSObject.Properties[$Name]
    if ($null -ne $property) {
        $property.Value = $Value
    } else {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
    }
}

function ConvertFrom-JsonText {
    # JSON 글자 -> 객체.
    # PowerShell 7.5 이상의 ConvertFrom-Json 은 날짜처럼 생긴 문자열을 DateTime 으로 바꿔 버린다.
    # 그러면 다시 쓸 때 원래 글자와 달라지므로, -DateKind String 이 있으면 문자열 그대로 받는다.
    param([string]$Text)
    $command = Get-Command ConvertFrom-Json
    if ($command.Parameters.ContainsKey('DateKind')) { return ($Text | ConvertFrom-Json -DateKind String) }
    return ($Text | ConvertFrom-Json)
}

function Read-JsonFile {
    # JSON 파일을 객체로 읽는다.
    #   파일 없음            -> $null
    #   비어 있음            -> 빈 객체
    #   깨짐 / 객체가 아님   -> 설치를 멈춘다(그 파일을 덮어쓰지 않기 위해)
    # ReadAllText 는 앞의 UTF-8 BOM 을 알아서 뗀다(메모장 / PowerShell 5.1 로 저장한 파일).
    param([string]$Path, [string]$Label)
    if (-not [System.IO.File]::Exists($Path)) { return $null }
    $text = [System.IO.File]::ReadAllText($Path, $script:Utf8NoBom)
    if ($text.Trim().Length -eq 0) { return (New-Object PSObject) }
    $data = $null
    try {
        $data = ConvertFrom-JsonText $text
    } catch {
        Stop-Install ($Label + ' is not valid JSON, so nothing was changed: ' + $Path)
    }
    if (-not ($data -is [System.Management.Automation.PSCustomObject])) {
        Stop-Install ($Label + ' must be a JSON object, so nothing was changed: ' + $Path)
    }
    return $data
}

function ConvertTo-JsonString {
    # 문자열 -> JSON 문자열 리터럴. 따옴표 / 역슬래시 / 제어 문자만 이스케이프하고 나머지(한글 등)는 그대로 둔다.
    param([string]$Text)
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($code -eq 34)      { [void]$builder.Append($script:Backslash + '"') }
        elseif ($code -eq 92)  { [void]$builder.Append($script:Backslash + $script:Backslash) }
        elseif ($code -eq 10)  { [void]$builder.Append($script:Backslash + 'n') }
        elseif ($code -eq 13)  { [void]$builder.Append($script:Backslash + 'r') }
        elseif ($code -eq 9)   { [void]$builder.Append($script:Backslash + 't') }
        elseif ($code -lt 32)  { [void]$builder.Append($script:Backslash + 'u' + $code.ToString('x4')) }
        else                   { [void]$builder.Append($ch) }
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function ConvertTo-JsonText {
    # 객체 -> JSON 글자 (2칸 들여쓰기).
    # ConvertTo-Json 을 쓰지 않는 이유:
    #   - 5.1 은 들여쓰기가 들쭉날쭉하고 < > & ' 를 < 처럼 바꿔 써서, 사람이 고치는 settings.json 이 보기 나빠진다.
    #   - 5.1 과 7 의 출력 모양이 달라 테스트로 비교하기 어렵다.
    # 키 순서는 읽은 그대로 유지한다. 숫자는 로캘과 상관없이 '.' 소수점으로 쓴다.
    param($Value, [int]$Level = 0)
    $pad = '  ' * $Level
    $innerPad = '  ' * ($Level + 1)
    $invariant = [System.Globalization.CultureInfo]::InvariantCulture

    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
    if ($Value -is [string]) { return (ConvertTo-JsonString $Value) }
    if ($Value -is [DateTime]) { return (ConvertTo-JsonString $Value.ToString('o', $invariant)) }
    if ($Value -is [double] -or $Value -is [single]) { return $Value.ToString('R', $invariant) }
    if ($Value -is [ValueType]) { return $Value.ToString($null, $invariant) }   # int / long / decimal / BigInteger

    # 객체: 해시테이블([ordered] 포함) 또는 ConvertFrom-Json 결과
    $pairs = $null
    if ($Value -is [System.Collections.IDictionary]) {
        $pairs = @(foreach ($key in $Value.Keys) { ,@([string]$key, $Value[$key]) })
    } elseif ($Value -is [System.Management.Automation.PSCustomObject]) {
        $pairs = @(foreach ($property in $Value.PSObject.Properties) { ,@($property.Name, $property.Value) })
    }
    if ($null -ne $pairs) {
        if ($pairs.Count -eq 0) { return '{}' }
        $items = foreach ($pair in $pairs) {
            $innerPad + (ConvertTo-JsonString $pair[0]) + ': ' + (ConvertTo-JsonText $pair[1] ($Level + 1))
        }
        return ('{' + "`n" + (@($items) -join (',' + "`n")) + "`n" + $pad + '}')
    }

    # 배열
    if ($Value -is [System.Collections.IEnumerable]) {
        $elements = @(foreach ($element in $Value) { ,$element })
        if ($elements.Count -eq 0) { return '[]' }
        $items = foreach ($element in $elements) { $innerPad + (ConvertTo-JsonText $element ($Level + 1)) }
        return ('[' + "`n" + (@($items) -join (',' + "`n")) + "`n" + $pad + ']')
    }

    # 그 밖의 값은 문자열로 쓴다.
    return (ConvertTo-JsonString ([string]$Value))
}

function Write-JsonFile {
    # 객체를 JSON 파일로 쓴다. UTF-8(BOM 없음) + LF. 폴더가 없으면 만든다.
    param([string]$Path, $Value)
    $dir = Split-Path -Parent $Path
    if (-not [System.IO.Directory]::Exists($dir)) { [void][System.IO.Directory]::CreateDirectory($dir) }
    [System.IO.File]::WriteAllText($Path, ((ConvertTo-JsonText $Value) + "`n"), $script:Utf8NoBom)
}

function Backup-File {
    # 파일을 <이름>.bak-yyyyMMdd-HHmmss 로 복사해 두고 그 경로를 돌려준다. 같은 이름이 있으면 -2, -3 ... 을 붙인다.
    param([string]$Path)
    $stamp = [DateTime]::Now.ToString('yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)
    $backup = $Path + '.bak-' + $stamp
    $number = 2
    while ([System.IO.File]::Exists($backup)) {
        $backup = $Path + '.bak-' + $stamp + '-' + $number
        $number++
    }
    [System.IO.File]::Copy($Path, $backup)
    return $backup
}

# ============================================================================
# 설정 값
# ============================================================================

function Get-ModeNames {
    # config.default.json 의 modes 에 있는 모드 이름(소문자)
    param($Defaults)
    $modes = Get-Prop $Defaults 'modes'
    if ($null -eq $modes) { return @() }
    return @($modes.PSObject.Properties | ForEach-Object { $_.Name.ToLowerInvariant() })
}

function Get-ThemeNames {
    # auto + palettes/*.json 의 이름(소문자)
    $names = New-Object System.Collections.Generic.List[string]
    $names.Add('auto')
    $themeDir = Join-Path $script:RootDir 'palettes'
    foreach ($file in @(Get-ChildItem -LiteralPath $themeDir -Filter '*.json' | Sort-Object Name)) {
        $names.Add([System.IO.Path]::GetFileNameWithoutExtension($file.Name).ToLowerInvariant())
    }
    # 쉼표 없이 돌려준다: 호출하는 쪽이 @( ) 로 감싸 배열로 받는다(쉼표까지 쓰면 배열이 한 겹 더 싸인다).
    return $names.ToArray()
}

function Get-HideableItems {
    # 숨길 수 있는 항목: 모드의 줄 정의(modes.<모드>.lines)에 있는 이름에서 구분자 '|' 와 항상 표시하는 항목을 뺀 것.
    # $ModeName 을 비우면 모든 모드의 항목을 합친다(-Hide 인자 검사용. 나중에 모드를 바꿔도 hide 가 유지되므로).
    param($Defaults, [string]$ModeName = '')
    $modes = Get-Prop $Defaults 'modes'
    $modeNames = @(Get-ModeNames $Defaults)
    if ($ModeName.Length -gt 0) { $modeNames = @($ModeName) }
    $items = New-Object System.Collections.Generic.List[string]
    foreach ($name in $modeNames) {
        $lines = Get-Prop (Get-Prop $modes $name) 'lines'
        foreach ($line in @($lines)) {
            foreach ($token in @($line)) {
                $item = ([string]$token).Trim().ToLowerInvariant()
                if ($item -eq '|' -or $item.Length -eq 0) { continue }
                if ($script:AlwaysShown -contains $item) { continue }
                if (-not $items.Contains($item)) { $items.Add($item) }
            }
        }
    }
    return $items.ToArray()   # 호출하는 쪽이 @( ) 로 감싼다(Get-ThemeNames 와 같은 이유로 쉼표 없음)
}

function ConvertTo-HideList {
    # -Hide 값 / 터미널 입력 -> 항목 이름 목록(소문자, 중복 없음). 쉼표나 공백으로 나눈다. 'none' 은 "숨기지 않음".
    param([string[]]$Values)
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($value in @($Values)) {
        foreach ($part in ([string]$value -split '[,\s]+')) {
            $name = $part.Trim().ToLowerInvariant()
            if ($name.Length -eq 0 -or $name -eq 'none') { continue }
            if (-not $list.Contains($name)) { $list.Add($name) }
        }
    }
    return ,$list.ToArray()
}

function Read-Choice {
    # 터미널에서 목록 중 하나를 고르게 한다. 번호나 이름으로 답하고, Enter 만 치면 기본값.
    param([string]$Question, [string[]]$Choices, [string]$Default)
    while ($true) {
        Write-Host ''
        Write-Host $Question
        for ($i = 0; $i -lt $Choices.Count; $i++) {
            $mark = ''
            if ($Choices[$i] -eq $Default) { $mark = '  (default)' }
            Write-Host ('    ' + ($i + 1) + ') ' + $Choices[$i] + $mark)
        }
        $answer = Read-Host ('  Choose 1-' + $Choices.Count + ' or type a name [' + $Default + ']')
        if ($null -eq $answer) { return $Default }
        $answer = $answer.Trim().ToLowerInvariant()
        if ($answer.Length -eq 0) { return $Default }
        $number = 0
        if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $Choices.Count) { return $Choices[$number - 1] }
        if ($Choices -contains $answer) { return $answer }
        Write-Host ('  Unknown choice: ' + $answer)
    }
}

function Read-HideItems {
    # 터미널에서 숨길 항목을 묻는다. 고른 모드에 있는 항목만 받는다.
    param([string[]]$Choices, [string]$ModeName)
    while ($true) {
        Write-Host ''
        Write-Host ('Items you can hide in ' + $ModeName + ' mode (folder, model and context are always shown):')
        Write-Host ('    ' + ($Choices -join ', '))
        $answer = Read-Host '  Items to hide, comma separated [none]'
        $items = ConvertTo-HideList @([string]$answer)
        $unknown = @($items | Where-Object { $Choices -notcontains $_ })
        if ($unknown.Count -eq 0) { return ,$items }
        Write-Host ('  Not in ' + $ModeName + ' mode: ' + ($unknown -join ', '))
    }
}

# ============================================================================
# 렌더러 실행 / statusLine
# ============================================================================

function Invoke-Renderer {
    # 렌더러를 samples/normal.json 으로 한 번 실행한다(시험 실행 겸 미리보기).
    # 지금 이 스크립트를 실행 중인 PowerShell(5.1 또는 7)로 실행하고, CLAUDE_SL_HOME 으로 홈 폴더를 알려 준다.
    param([string]$ScriptPath, [string]$HomePath)
    if (-not [System.IO.File]::Exists($script:SamplePath)) { Stop-Install ('Sample input not found: ' + $script:SamplePath) }
    $inputBytes = [System.IO.File]::ReadAllBytes($script:SamplePath)

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = (Get-Process -Id $PID).Path
    $arguments = '-NoProfile '
    if ($script:IsWin) { $arguments += '-ExecutionPolicy Bypass ' }
    $startInfo.Arguments = $arguments + '-File "' + $ScriptPath + '"'
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = $script:Utf8NoBom
    $startInfo.StandardErrorEncoding = $script:Utf8NoBom
    $startInfo.EnvironmentVariables['CLAUDE_SL_HOME'] = $HomePath
    foreach ($name in $script:PreviewRemoveEnv) {
        if ($startInfo.EnvironmentVariables.ContainsKey($name)) { $startInfo.EnvironmentVariables.Remove($name) }
    }

    $process = [System.Diagnostics.Process]::Start($startInfo)
    try {
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        try {
            $stdin = $process.StandardInput.BaseStream
            $stdin.Write($inputBytes, 0, $inputBytes.Length)
            $stdin.Close()
        } catch {
            # 렌더러가 stdin 을 읽기 전에 끝난 경우. 결과는 exit code 로 판단한다.
        }
        if (-not $process.WaitForExit(30000)) {
            try { $process.Kill() } catch { }
            return [pscustomobject]@{ Ok = $false; Text = ''; Detail = 'timed out after 30 seconds' }
        }
        $process.WaitForExit()
        $text = [string]$outTask.Result
        $detail = ('exit code ' + $process.ExitCode + ' ' + [string]$errTask.Result).Trim()
        return [pscustomobject]@{ Ok = ($process.ExitCode -eq 0 -and $text.Trim().Length -gt 0); Text = $text; Detail = $detail }
    } finally {
        $process.Dispose()
    }
}

function Show-Preview {
    # 렌더러 출력(색 포함)을 들여 써서 보여준다.
    param([string]$Text)
    foreach ($line in $Text.TrimEnd("`n").Split("`n")) { Write-Host ('    ' + $line) }
}

function Get-StatusLineCommand {
    # settings.json 의 statusLine.command 에 넣을 명령. 경로는 '/' 로 쓴다(JSON 안에서 역슬래시 이스케이프를 피하려고).
    #   Windows : 내장 Windows PowerShell 5.1
    #   그 밖   : PowerShell 7 (pwsh). Mac 은 pwsh 설치가 필요하다.
    param([string]$ScriptPath)
    $path = $ScriptPath.Replace($script:Backslash, '/')
    if ($script:IsWin) { return ('powershell -NoProfile -ExecutionPolicy Bypass -File "' + $path + '"') }
    return ('pwsh -NoProfile -File "' + $path + '"')
}

function Test-OurStatusLine {
    # statusLine 이 이 렌더러(~/.claude/jin-claude-statusline/statusline.ps1)를 가리키는지.
    param($StatusLine)
    $command = [string](Get-Prop $StatusLine 'command')
    if ($command.Length -eq 0) { return $false }
    $normalized = $command.Replace($script:Backslash, '/').ToLowerInvariant()
    return $normalized.Contains(('/.claude/' + $script:AppName + '/statusline.ps1').ToLowerInvariant())
}

function New-OurStatusLine {
    # settings.json 에 넣을 statusLine 값을 만든다.
    # 이미 이 렌더러를 가리키고 있으면(다시 설치 / 업데이트) 사용자가 넣은 다른 키(padding 등)를 유지한다.
    # refreshInterval 60: 응답이 없을 때도 1분마다 다시 그려 날짜 / 리셋 시각 / 페이스 색이 오래 멈춰 있지 않게 한다.
    param($Current, [string]$RendererPath)
    $statusLine = [ordered]@{}
    if ((Test-OurStatusLine $Current) -and $Current -is [System.Management.Automation.PSCustomObject]) {
        foreach ($property in $Current.PSObject.Properties) { $statusLine[$property.Name] = $property.Value }
    }
    $statusLine['type'] = 'command'
    $statusLine['command'] = Get-StatusLineCommand $RendererPath
    $statusLine['refreshInterval'] = 60
    return $statusLine
}

# ============================================================================
# 렌더러 파일 / 버전
# ============================================================================

function Get-PluginVersion {
    # 이 폴더(플러그인)의 버전: .claude-plugin/plugin.json 의 version. 파일이 없거나 깨졌거나 값이 없으면 $null.
    # (버전은 화면 표시용이라 읽지 못해도 설치 / 업데이트를 멈추지 않는다.)
    $path = Join-Path (Join-Path $script:RootDir '.claude-plugin') 'plugin.json'
    $manifest = $null
    try { $manifest = Read-JsonFile $path 'plugin.json' } catch { return $null }
    $version = [string](Get-Prop $manifest 'version')
    if ($version.Trim().Length -eq 0) { return $null }
    return $version.Trim()
}

function Get-InstalledVersion {
    # 지금 설치된 버전: ~/.claude/jin-claude-statusline/version.txt. 없으면(version.txt 를 쓰기 전 버전으로 설치) $null.
    param([hashtable]$Paths)
    if (-not [System.IO.File]::Exists($Paths.Version)) { return $null }
    $text = ''
    try { $text = [System.IO.File]::ReadAllText($Paths.Version, $script:Utf8NoBom).Trim() } catch { return $null }
    if ($text.Length -eq 0) { return $null }
    return $text
}

function Copy-RendererFiles {
    # 렌더러(statusline.ps1), config.default.json, palettes/*.json 과 version.txt 를 $TargetDir 에 쓴다.
    # 렌더러는 자기 폴더에서 config.default.json 과 palettes/ 를 찾으므로 이 세 가지가 함께 있어야 한다.
    param([string]$TargetDir)
    $themeTarget = Join-Path $TargetDir 'palettes'
    [void][System.IO.Directory]::CreateDirectory($themeTarget)
    foreach ($name in @('statusline.ps1', 'config.default.json')) {
        [System.IO.File]::Copy((Join-Path $script:RootDir $name), (Join-Path $TargetDir $name), $true)
    }
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $script:RootDir 'palettes') -Filter '*.json')) {
        [System.IO.File]::Copy($file.FullName, (Join-Path $themeTarget $file.Name), $true)
    }
    $versionPath = Join-Path $TargetDir 'version.txt'
    $version = Get-PluginVersion
    if ($null -ne $version) {
        [System.IO.File]::WriteAllText($versionPath, ($version + "`n"), $script:Utf8NoBom)
    } elseif ([System.IO.File]::Exists($versionPath)) {
        # 버전을 모르면 예전 버전 번호를 남겨 두지 않는다(잘못된 번호를 보여 주지 않게)
        [System.IO.File]::Delete($versionPath)
    }
}

# ============================================================================
# 설치 / 제거
# ============================================================================

function Invoke-Uninstall {
    param([hashtable]$Paths)
    Write-Host ('Uninstalling ' + $script:AppName)

    # 1. settings.json: 이 렌더러를 가리킬 때만 되돌린다. 깨져 있으면 아무것도 지우지 않고 멈춘다
    #    (렌더러를 먼저 지우면 상태줄이 없는 파일을 가리키게 되므로).
    $settings = Read-JsonFile $Paths.Settings 'settings.json'
    if ($null -eq $settings) {
        Write-Step ('No settings.json: ' + $Paths.Settings)
    } elseif (Test-OurStatusLine (Get-Prop $settings 'statusLine')) {
        $previous = $null
        if ([System.IO.File]::Exists($Paths.Previous)) {
            try { $previous = Read-JsonFile $Paths.Previous 'previous statusLine' } catch { $previous = $null }
        }
        $backup = Backup-File $Paths.Settings
        Write-Step ('Backed up settings.json: ' + $backup)
        if ($null -ne $previous) {
            Set-Prop $settings 'statusLine' $previous
            Write-Step 'Restored your previous statusLine.'
        } else {
            $settings.PSObject.Properties.Remove('statusLine')
            Write-Step 'Removed statusLine from settings.json.'
        }
        Write-JsonFile $Paths.Settings $settings
    } else {
        Write-Step 'statusLine does not point to jin-claude-statusline, so settings.json was left unchanged.'
    }

    # 2. 개인 설정 파일과 설치 폴더
    if ([System.IO.File]::Exists($Paths.Personal)) {
        [System.IO.File]::Delete($Paths.Personal)
        Write-Step ('Deleted ' + $Paths.Personal)
    }
    if ([System.IO.Directory]::Exists($Paths.Data)) {
        Remove-Item -LiteralPath $Paths.Data -Recurse -Force
        Write-Step ('Deleted ' + $Paths.Data)
    }
    Write-Host ''
    Write-Host 'Done. Backups of settings.json were kept next to it.'
    Write-Host ('To remove the plugin as well: /plugin uninstall ' + $script:AppName + '@' + $script:AppName)
}

function Invoke-Install {
    param([hashtable]$Paths, $Bound)   # $Bound: $PSBoundParameters (Dictionary 라서 [hashtable] 로 받지 않는다)

    $defaults = Read-JsonFile (Join-Path $script:RootDir 'config.default.json') 'config.default.json'
    if ($null -eq $defaults) { Stop-Install ('config.default.json not found in ' + $script:RootDir) }
    $modeNames = @(Get-ModeNames $defaults)
    $themeNames = @(Get-ThemeNames)
    $allHideable = @(Get-HideableItems $defaults)

    # --- 1. 무엇을 바꿀지 정한다 (인자 또는 터미널 질문) -----------------
    $newMode = $null
    $newTheme = $null
    $newHide = $null
    $interactive = (-not $ConfigOnly) -and -not ($Bound.ContainsKey('Mode') -or $Bound.ContainsKey('Hide') -or $Bound.ContainsKey('Theme'))
    if ($interactive) {
        Write-Host ($script:AppName + ' setup')
        $newMode = Read-Choice 'Display mode:' $modeNames 'default'
        $newHide = Read-HideItems @(Get-HideableItems $defaults $newMode) $newMode
        $newTheme = Read-Choice 'Theme (auto follows the Claude Code light/dark theme):' $themeNames 'auto'
        Write-Host ''
    } else {
        if ($Bound.ContainsKey('Mode')) {
            $newMode = $Mode.Trim().ToLowerInvariant()
            if ($modeNames -notcontains $newMode) { Stop-Install ('Unknown mode "' + $Mode + '". Use one of: ' + ($modeNames -join ', ')) }
        }
        if ($Bound.ContainsKey('Theme')) {
            $newTheme = $Theme.Trim().ToLowerInvariant()
            if ($themeNames -notcontains $newTheme) { Stop-Install ('Unknown theme "' + $Theme + '". Use one of: ' + ($themeNames -join ', ')) }
        }
        if ($Bound.ContainsKey('Hide')) {
            $newHide = ConvertTo-HideList $Hide
            $unknown = @($newHide | Where-Object { $allHideable -notcontains $_ })
            if ($unknown.Count -gt 0) { Stop-Install ('Unknown items to hide: ' + ($unknown -join ', ') + '. Use any of: ' + ($allHideable -join ', ')) }
        }
        if ($ConfigOnly -and $null -eq $newMode -and $null -eq $newTheme -and $null -eq $newHide) {
            Stop-Install 'Nothing to change: give -Mode, -Theme or -Hide.'
        }
    }

    # --- 2. 기존 파일을 먼저 모두 읽는다 (깨져 있으면 여기서 멈춰 아무것도 바뀌지 않는다) ---
    $personal = Read-JsonFile $Paths.Personal 'Personal settings'
    if ($null -eq $personal) { $personal = New-Object PSObject }
    $settings = $null
    $settingsExisted = $false
    if (-not $ConfigOnly) {
        $settings = Read-JsonFile $Paths.Settings 'settings.json'
        $settingsExisted = ($null -ne $settings)
        if (-not $settingsExisted) { $settings = New-Object PSObject }
    }

    # --- 3. 개인 설정 ------------------------------------------------------
    if ($null -ne $newMode) { Set-Prop $personal 'mode' $newMode }
    if ($null -ne $newTheme) { Set-Prop $personal 'theme' $newTheme }
    if ($null -ne $newHide) { Set-Prop $personal 'hide' ([object[]]$newHide) }
    Write-JsonFile $Paths.Personal $personal
    Write-Step ('Saved personal settings: ' + $Paths.Personal)
    # Get-Prop 은 배열을 한 덩어리로 돌려주므로 변수에 먼저 받은 뒤 @( ) 로 감싼다(바로 감싸면 한 겹 더 싸인다).
    $savedHide = Get-Prop $personal 'hide'
    Write-Step ('  mode = ' + [string](Get-Prop $personal 'mode') + ', theme = ' + [string](Get-Prop $personal 'theme') + ', hide = [' + (@($savedHide) -join ', ') + ']')

    $installed = Join-Path $Paths.Data 'statusline.ps1'
    if ($ConfigOnly) {
        # 설정만 바꿨을 때: 설치된 렌더러가 있으면 그것으로, 없으면 이 폴더의 렌더러로 미리보기
        $renderer = $installed
        if (-not [System.IO.File]::Exists($renderer)) { $renderer = Join-Path $script:RootDir 'statusline.ps1' }
        $run = Invoke-Renderer $renderer $Paths.Home
        Write-Host ''
        Write-Host 'Preview (sample data):'
        if ($run.Ok) { Show-Preview $run.Text } else { Write-Step ('Preview failed: ' + $run.Detail) }
        Write-Host ''
        Write-Host 'Done. The status line picks this up on its next refresh (no restart needed).'
        return
    }

    # --- 4. 렌더러를 고정 경로로 복사 ---------------------------------------
    Copy-RendererFiles $Paths.Data
    Write-Step ('Copied the renderer to ' + $Paths.Data)

    # --- 5. 시험 실행: 실패하면 settings.json 을 건드리지 않는다 -----------------
    $run = Invoke-Renderer $installed $Paths.Home
    if (-not $run.Ok) {
        Stop-Install ('The installed renderer failed its test run (' + $run.Detail + '), so settings.json was not changed.')
    }
    Write-Step 'Test run passed.'

    # --- 6. settings.json 의 statusLine ------------------------------------
    $current = Get-Prop $settings 'statusLine'
    $isOurs = Test-OurStatusLine $current
    if (-not $isOurs) {
        if ($null -ne $current) {
            # 다른 상태줄을 쓰고 있었다 -> 제거할 때 되돌릴 수 있게 저장
            Write-JsonFile $Paths.Previous $current
            Write-Step ('Saved your previous statusLine to ' + $Paths.Previous)
        } elseif ([System.IO.File]::Exists($Paths.Previous)) {
            # 상태줄이 없었다 -> 예전에 저장해 둔 것은 더 이상 맞지 않으므로 지운다
            [System.IO.File]::Delete($Paths.Previous)
        }
    }
    $statusLine = New-OurStatusLine $current $installed
    if ($settingsExisted) {
        $backup = Backup-File $Paths.Settings
        Write-Step ('Backed up settings.json: ' + $backup)
    }
    Set-Prop $settings 'statusLine' $statusLine
    Write-JsonFile $Paths.Settings $settings
    Write-Step ('Updated statusLine in ' + $Paths.Settings)

    # --- 7. 결과 ----------------------------------------------------------
    Write-Host ''
    Write-Host 'Preview (sample data):'
    Show-Preview $run.Text
    Write-Host ''
    Write-Host 'Done. The new status line appears on the next refresh (no restart needed).'
}

function Invoke-Update {
    # 설치된 상태줄을 이 폴더의 버전으로 바꾼다. 개인 설정은 건드리지 않는다. (맨 위 -Update 설명 참고)
    param([hashtable]$Paths)
    Write-Host ('Updating ' + $script:AppName)

    # --- 1. 설치되어 있는지 먼저 본다 (아니면 아무것도 바꾸지 않는다) ------------------
    $settings = Read-JsonFile $Paths.Settings 'settings.json'
    $current = Get-Prop $settings 'statusLine'
    if (-not (Test-OurStatusLine $current)) {
        Stop-Install ($script:AppName + ' is not installed (statusLine in ' + $Paths.Settings + ' does not point to it). Run /' + $script:AppName + ':setup first.')
    }

    # --- 2. 버전 ------------------------------------------------------------
    # 설치된 버전과 같아도 멈추지 않는다: 같은 버전 안에서 파일이 지워졌거나 손상됐을 때 다시 복사하는 데도 쓴다.
    $oldVersion = Get-InstalledVersion $Paths
    $newVersion = Get-PluginVersion
    $oldText = 'unknown'
    $newText = 'unknown'
    if ($null -ne $oldVersion) { $oldText = $oldVersion }
    if ($null -ne $newVersion) { $newText = $newVersion }
    if ($null -ne $oldVersion -and $oldVersion -eq $newVersion) {
        Write-Step ('Already up to date (version ' + $newText + '). Copying the files again anyway.')
    } else {
        Write-Step ('Version: ' + $oldText + ' -> ' + $newText)
    }

    # --- 3. 임시 폴더에서 시험 실행 ----------------------------------------------
    # 고정 경로에 바로 복사하면, 새 렌더러가 실패할 때 지금 쓰는 상태줄까지 깨진다. 그래서 먼저 임시 폴더에서 돌려 본다.
    $staging = Join-Path ([System.IO.Path]::GetTempPath()) ($script:AppName + '-update-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        Copy-RendererFiles $staging
        $run = Invoke-Renderer (Join-Path $staging 'statusline.ps1') $Paths.Home
        if (-not $run.Ok) {
            Stop-Install ('The new renderer failed its test run (' + $run.Detail + '). The installed status line and settings.json were not changed.')
        }
        Write-Step 'Test run passed.'
    } finally {
        if ([System.IO.Directory]::Exists($staging)) {
            try { Remove-Item -LiteralPath $staging -Recurse -Force } catch { }
        }
    }

    # --- 4. 고정 경로로 복사 ------------------------------------------------------
    Copy-RendererFiles $Paths.Data
    Write-Step ('Copied the renderer to ' + $Paths.Data)

    # --- 5. statusLine: 바뀔 것이 있을 때만 백업하고 쓴다 ----------------------------
    # (업데이트할 때마다 같은 내용의 백업 파일이 쌓이지 않게)
    $installed = Join-Path $Paths.Data 'statusline.ps1'
    $statusLine = New-OurStatusLine $current $installed
    if ((ConvertTo-JsonText $statusLine) -ceq (ConvertTo-JsonText $current)) {
        Write-Step 'statusLine is already up to date, so settings.json was not changed.'
    } else {
        $backup = Backup-File $Paths.Settings
        Write-Step ('Backed up settings.json: ' + $backup)
        Set-Prop $settings 'statusLine' $statusLine
        Write-JsonFile $Paths.Settings $settings
        Write-Step ('Updated statusLine in ' + $Paths.Settings)
    }

    # --- 6. 결과: 미리보기는 3 의 시험 실행 출력을 다시 쓴다(고정 경로에 복사한 파일과 같은 파일이라 결과도 같다) ---
    Write-Host ''
    Write-Host 'Preview (sample data):'
    Show-Preview $run.Text
    Write-Host ''
    Write-Host ('Done. Updated to version ' + $newText + '. Your mode, theme and hidden items were kept.')
    Write-Host 'The new version appears on the next refresh (no restart needed).'
}

# ============================================================================
# 실행
# ============================================================================

$exitCode = 1
try {
    # 미리보기의 이모지 / 색이 깨지지 않게 화면 출력을 UTF-8 로 맞춘다.
    try { [Console]::OutputEncoding = $script:Utf8NoBom } catch { }

    if ($ConfigOnly -and $Uninstall) { Stop-Install '-ConfigOnly and -Uninstall cannot be used together.' }
    # -Update 는 개인 설정을 건드리지 않는 것이 목적이라, 설정을 바꾸는 인자와 함께 쓰지 못하게 한다.
    if ($Update -and ($ConfigOnly -or $Uninstall -or $PSBoundParameters.ContainsKey('Mode') -or $PSBoundParameters.ContainsKey('Hide') -or $PSBoundParameters.ContainsKey('Theme'))) {
        Stop-Install '-Update cannot be used with -ConfigOnly, -Uninstall, -Mode, -Hide or -Theme. To change settings, use setup / mode / theme.'
    }

    # 홈 폴더와 경로
    $homePath = $HOME
    if ($PSBoundParameters.ContainsKey('HomeDir')) { $homePath = $HomeDir }
    if ([string]::IsNullOrEmpty($homePath) -or -not [System.IO.Directory]::Exists($homePath)) {
        Stop-Install ('Home folder not found: ' + $homePath)
    }
    $homePath = [System.IO.Path]::GetFullPath($homePath)
    $claudeDir = Join-Path $homePath '.claude'
    $dataDir = Join-Path $claudeDir $script:AppName
    $paths = @{
        Home     = $homePath
        Claude   = $claudeDir
        Data     = $dataDir                                                     # 렌더러 복사본 / error.log
        Personal = Join-Path $claudeDir ($script:AppName + '.json')             # 개인 설정
        Settings = Join-Path $claudeDir 'settings.json'                         # Claude Code 사용자 설정
        Previous = Join-Path $dataDir 'previous-statusline.json'                # 설치 전 statusLine
        Version  = Join-Path $dataDir 'version.txt'                             # 설치된 플러그인 버전
    }

    if ($Uninstall) {
        Invoke-Uninstall $paths
    } elseif ($Update) {
        Invoke-Update $paths
    } else {
        Invoke-Install $paths $PSBoundParameters
    }
    $exitCode = 0
} catch {
    Write-Host ''
    Write-Host ('ERROR: ' + [string]$_.Exception.Message)
    $exitCode = 1
}
exit $exitCode
