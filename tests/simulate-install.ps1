<#
.SYNOPSIS
    설치 시뮬레이션: 가짜 홈 폴더에 scripts/install.ps1 로 설치 -> 설정 변경 -> 제거를 차례로 해 보고 결과를 보여준다.

.DESCRIPTION
    실제 ~/.claude 는 건드리지 않는다. 임시 폴더에 가짜 홈을 만들고 install.ps1 에 -HomeDir 로 넘긴다.
      0. 가짜 홈 준비: ~/.claude.json(가짜 이메일)과, 다른 설정 + "기존 상태줄"이 들어 있는 settings.json
      1. 설치 (터미널 질문에 직접 답한다)
      2. 설치 결과: settings.json / 개인 설정 / 만들어진 파일
      3. /jin-claude-statusline:mode full 에 해당하는 설정 변경
      4. /jin-claude-statusline:theme latte 에 해당하는 설정 변경
      5. 제거: 기존 상태줄로 돌아왔는지 확인
    끝에 실제 ~/.claude/settings.json 이 시작 때와 같은지(해시)도 확인한다. 실제 파일은 읽기만 한다.

    단계마다 Enter 를 눌러야 넘어간다. 새 창에서 실행하려면:
      Start-Process powershell -ArgumentList '-NoExit','-NoProfile','-ExecutionPolicy','Bypass','-File','tests\simulate-install.ps1'

    이 파일도 UTF-8 BOM + CRLF 로 저장한다(한글 안내 문구가 있어서 BOM 이 필요하다).
#>
[CmdletBinding()]
param()

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$RepoRoot   = Split-Path -Parent $PSScriptRoot
$Install    = Join-Path (Join-Path $RepoRoot 'scripts') 'install.ps1'
$Engine     = (Get-Process -Id $PID).Path            # 지금 이 스크립트를 실행 중인 PowerShell 로 install.ps1 도 실행한다
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)
$RealSettings = Join-Path (Join-Path $HOME '.claude') 'settings.json'

# 가짜 홈에 넣을 settings.json: 다른 설정이 그대로 남는지, 기존 상태줄이 되돌아오는지 보려고 둘 다 넣어 둔다.
$OriginalSettings = @'
{
  "theme": "dark",
  "permissions": {
    "allow": ["Bash(git status)"]
  },
  "statusLine": {
    "type": "command",
    "command": "powershell -NoProfile -File \"C:/Users/me/old-statusline.ps1\""
  }
}
'@

function Write-Title {
    param([string]$Text)
    Write-Host ''
    Write-Host ('=' * 70) -ForegroundColor DarkCyan
    Write-Host $Text -ForegroundColor Cyan
    Write-Host ('=' * 70) -ForegroundColor DarkCyan
}

function Show-File {
    # 파일 내용을 들여 써서 보여준다. 없으면 (없음).
    param([string]$Path, [string]$Label)
    Write-Host ''
    Write-Host ('[' + $Label + ']  ' + $Path) -ForegroundColor Yellow
    if (-not [System.IO.File]::Exists($Path)) { Write-Host '    (없음)'; return }
    foreach ($line in [System.IO.File]::ReadAllLines($Path, $Utf8NoBom)) { Write-Host ('    ' + $line) }
}

function Show-Tree {
    # 가짜 홈의 .claude 아래 파일 목록
    param([string]$Dir)
    Write-Host ''
    Write-Host ('[파일 목록]  ' + $Dir) -ForegroundColor Yellow
    foreach ($file in @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force | Sort-Object FullName)) {
        Write-Host ('    ' + $file.FullName.Substring($Dir.Length + 1))
    }
}

function Wait-Next {
    Write-Host ''
    [void](Read-Host '계속하려면 Enter')
}

function Invoke-Install {
    # install.ps1 을 가짜 홈으로 실행한다. 같은 창에서 실행하므로 설치 질문에 직접 답할 수 있다.
    param([string[]]$Arguments = @())
    & $Engine -NoProfile -ExecutionPolicy Bypass -File $Install -HomeDir $script:FakeHome @Arguments
    Write-Host ('    (install.ps1 exit code ' + $LASTEXITCODE + ')') -ForegroundColor DarkGray
}

try {
    try { [Console]::OutputEncoding = $Utf8NoBom } catch { }
    try { $Host.UI.RawUI.WindowTitle = 'jin-claude-statusline 설치 시뮬레이션' } catch { }

    # --- 0. 가짜 홈 -----------------------------------------------------------
    $stamp = [DateTime]::Now.ToString('yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)
    $script:FakeHome = Join-Path ([System.IO.Path]::GetTempPath()) ('jin-claude-statusline-sim-' + $stamp)
    $fakeClaude = Join-Path $script:FakeHome '.claude'
    [void][System.IO.Directory]::CreateDirectory($fakeClaude)
    [System.IO.File]::WriteAllText((Join-Path $script:FakeHome '.claude.json'), '{ "oauthAccount": { "emailAddress": "user@example.com" } }', $Utf8NoBom)
    $fakeSettings = Join-Path $fakeClaude 'settings.json'
    [System.IO.File]::WriteAllText($fakeSettings, $OriginalSettings, $Utf8NoBom)

    # 실제 settings.json 은 해시만 재 둔다(읽기만 한다).
    $realHash = $null
    if ([System.IO.File]::Exists($RealSettings)) { $realHash = (Get-FileHash -LiteralPath $RealSettings -Algorithm SHA256).Hash }

    Write-Title '0. 준비: 가짜 홈 폴더 (실제 ~/.claude 는 건드리지 않습니다)'
    Write-Host ('    가짜 홈   : ' + $script:FakeHome)
    Write-Host ('    설치 도구 : ' + $Install)
    Write-Host ('    실행 엔진 : ' + $Engine)
    Show-File $fakeSettings '설치 전 settings.json (다른 설정 + 기존 상태줄)'
    Wait-Next

    # --- 1. 설치 --------------------------------------------------------------
    Write-Title '1. 설치 (/jin-claude-statusline:setup 이 하는 일. 질문에 직접 답해 보세요)'
    Write-Host '    번호나 이름으로 답하고, Enter 만 치면 기본값입니다.'
    Write-Host '    숨길 항목은 쉼표로 여러 개(예: email,cache), Enter 만 치면 전부 표시입니다.'
    Invoke-Install
    Wait-Next

    # --- 2. 설치 결과 ---------------------------------------------------------
    Write-Title '2. 설치 결과'
    Show-File $fakeSettings '설치 후 settings.json (statusLine 만 바뀜, 다른 설정은 그대로)'
    Show-File (Join-Path $fakeClaude 'jin-claude-statusline.json') '개인 설정'
    Show-File (Join-Path (Join-Path $fakeClaude 'jin-claude-statusline') 'previous-statusline.json') '저장해 둔 기존 상태줄 (제거할 때 되돌림)'
    Show-Tree $fakeClaude
    Wait-Next

    # --- 3. 모드 변경 ---------------------------------------------------------
    Write-Title '3. 모드 변경 (/jin-claude-statusline:mode full)'
    Invoke-Install @('-ConfigOnly', '-Mode', 'full')
    Wait-Next

    # --- 4. 테마 변경 ---------------------------------------------------------
    Write-Title '4. 테마 변경 (/jin-claude-statusline:theme latte)'
    Invoke-Install @('-ConfigOnly', '-Theme', 'latte')
    Wait-Next

    # --- 5. 제거 --------------------------------------------------------------
    Write-Title '5. 제거 (/jin-claude-statusline:uninstall)'
    Invoke-Install @('-Uninstall')
    Show-File $fakeSettings '제거 후 settings.json'
    Show-Tree $fakeClaude

    # 기존 상태줄로 돌아왔는지: 처음 넣은 statusLine.command 와 비교
    $after = [System.IO.File]::ReadAllText($fakeSettings, $Utf8NoBom) | ConvertFrom-Json
    $original = $OriginalSettings | ConvertFrom-Json
    $restored = ($null -ne $after.PSObject.Properties['statusLine']) -and ($after.statusLine.command -eq $original.statusLine.command)
    Write-Host ''
    if ($restored) {
        Write-Host '    [확인] 기존 상태줄로 돌아왔습니다.' -ForegroundColor Green
    } else {
        Write-Host '    [확인 실패] 기존 상태줄로 돌아오지 않았습니다.' -ForegroundColor Red
    }

    # --- 실제 settings.json -------------------------------------------------
    $realSame = $true
    if ($null -ne $realHash) { $realSame = ((Get-FileHash -LiteralPath $RealSettings -Algorithm SHA256).Hash -eq $realHash) }
    if ($realSame) {
        Write-Host ('    [확인] 실제 settings.json 은 그대로입니다: ' + $RealSettings) -ForegroundColor Green
    } else {
        Write-Host ('    [주의] 실제 settings.json 이 시뮬레이션 중에 바뀌었습니다(Claude Code 가 저장했을 수 있음): ' + $RealSettings) -ForegroundColor Yellow
    }

    # --- 정리 -----------------------------------------------------------------
    Write-Host ''
    $answer = Read-Host '가짜 홈 폴더를 지울까요? (y/N)'
    if ([string]$answer -match '^\s*[yY]') {
        Remove-Item -LiteralPath $script:FakeHome -Recurse -Force
        Write-Host '    지웠습니다.'
    } else {
        Write-Host ('    남겨 둡니다: ' + $script:FakeHome)
    }
    Write-Host ''
    Write-Host '시뮬레이션 끝. 이 창은 닫으셔도 됩니다.' -ForegroundColor Cyan
} catch {
    Write-Host ''
    Write-Host ('시뮬레이션 스크립트 오류: ' + [string]$_.Exception.Message) -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
}
