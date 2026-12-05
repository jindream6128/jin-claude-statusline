<#
.SYNOPSIS
    jin-claude-statusline 렌더러 - Claude Code 터미널 상태줄을 그린다.

.DESCRIPTION
    Claude Code 는 상태줄을 갱신할 때마다 이 스크립트를 실행하면서 세션 정보를 JSON 으로
    stdin 에 넘겨준다. 이 스크립트는 그 JSON 을 읽어 상태줄 텍스트를 stdout 에 출력한다.

    [실행]
      Windows : powershell -NoProfile -ExecutionPolicy Bypass -File "<경로>/statusline.ps1"
      macOS   : pwsh -NoProfile -File <경로>/statusline.ps1

    [꼭 지키는 규칙]
      1. 어떤 경우에도 최소 한 줄을 출력하고 exit 0 으로 끝낸다.
         (Claude Code 는 exit 0 이고 출력이 있을 때만 상태줄을 표시한다.)
      2. Windows PowerShell 5.1 과 PowerShell 7 양쪽에서 같은 파일로 동작한다.
         - 7 전용 문법(삼항 ?:, ??, ?., &&, ||)과 7 전용 변수($IsWindows 등)는 쓰지 않는다.
         - 경로는 Join-Path 와 $HOME 으로 만든다.
      3. 이 파일은 UTF-8 BOM + CRLF 로 저장한다.
         이모지 / ESC / 선 문자는 소스에 직접 쓰지 않고 코드포인트로 만든다.
         주석을 뺀 코드 부분은 ASCII 만 쓴다(BOM 이 사라져도 동작이 달라지지 않게).
         tests/run-samples.ps1 이 이 규칙을 검사한다.
      4. 외부 명령은 git 하나만 쓴다. stdin JSON 과 설정 파일은 ConvertFrom-Json 으로 읽는다.

    [환경변수]
      CLAUDE_SL_DUMP=1 : 마지막 stdin 원문을 ~/.claude/jin-claude-statusline/last-input.json 에 저장
      CLAUDE_SL_HOME   : (테스트용) 홈 폴더 대신 쓸 경로
      CLAUDE_SL_NOW    : (테스트용) 현재 시각 대신 쓸 Unix epoch 초

    [읽는 파일] 아래 파일은 모두 읽기만 한다.
      <이 스크립트 폴더>/config.default.json   : 기본 설정
      <이 스크립트 폴더>/palettes/<flavor>.json  : 테마(역할별 색)
      ~/.claude/jin-claude-statusline.json     : 개인 설정
      ~/.claude.json                           : 계정 이메일 (+ 예전 버전 Claude Code 의 theme 값)
      ~/.claude/settings.json                  : Claude Code 의 theme 값 (theme 설정이 auto 일 때만 읽는다)
    쓰는 곳은 ~/.claude/jin-claude-statusline/ (error.log, last-input.json) 과 임시 폴더의 git 캐시뿐이다.

    [들어 있는 기능]
      입력 읽기, 설정 로딩, 항목별 segment 함수, 줄 조립, 오류 대체 출력,
      테마 색(truecolor / ansi16), 사용량 바(block / smooth / round, block 의 높이), 컨텍스트 임계값 색, 페이스 색,
      폴더 / 브랜치 / 모델 / 계정의 하이라이트(배경색, 기본은 끔),
      모드별 표현 차이(Compact 의 짧은 표시), hide, CLAUDE_SL_MODE, 컨텍스트 경고, 좁은 터미널(dropOrder)
    설치 / 설정 변경 / 제거는 scripts/install.ps1 이 한다.
#>

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# ============================================================================
# 0. 초기화
# ============================================================================

function Initialize-State {
    # 스크립트 전체에서 쓰는 상수와 실행 중 상태를 한곳에서 만든다.
    # 맨 아래 main 의 try 안에서 호출하므로, 여기서 예외가 나도 마지막 한 줄은 출력된다.

    # --- 고정 이름 / 상수 ----------------------------------------------------
    $script:AppName          = 'jin-claude-statusline'
    $script:LastResortText   = 'jin-claude-statusline: error'    # 폴더/모델조차 못 읽었을 때의 한 줄
    $script:ModeNames        = @('compact', 'default', 'full')
    $script:DayNames         = @('Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat')   # [int]DayOfWeek 순서
    $script:ErrorLogMaxLines = 100     # error.log 는 최근 100줄만 유지
    $script:GitCacheSeconds  = 5       # git 결과 캐시 유지 시간(초)
    $script:GitTimeoutMs     = 2000    # git 이 이 시간 안에 안 끝나면 브랜치를 숨긴다

    # BOM 없는 UTF-8. 입력 해석 / 출력 / 파일 읽기와 쓰기에 모두 이 객체를 쓴다.
    $script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    # --- ESC 시퀀스 ----------------------------------------------------------
    # 굵게를 끌 때는 전체 리셋(ESC[0m) 대신 ESC[22m 을, 색을 끌 때는 ESC[39m(글자색만 기본값으로)을,
    # 배경색을 끌 때는 ESC[49m(배경색만 기본값으로)을 쓴다.
    # 셋을 따로 끄기 때문에 색 안에서 굵게를 켜고 꺼도, 배경 안에서 글자색을 꺼도 나머지는 그대로 유지된다.
    $script:Esc      = [string][char]27
    $script:BoldOn   = $script:Esc + '[1m'
    $script:BoldOff  = $script:Esc + '[22m'
    $script:ColorOff = $script:Esc + '[39m'
    $script:BackOff  = $script:Esc + '[49m'

    # --- 테마 / 색 -------------------------------------------------------------
    $script:ThemeNames = @('latte', 'frappe', 'macchiato', 'mocha')    # palettes/<이름>.json 이 하나씩 있다

    # 바의 "채운 부분" 색을 % 글자와 따로 정할 수 있는 역할(테마 파일의 barColors).
    # 바의 채운 부분은 'bar.<역할>' 이라는 이름의 색을 쓴다(예: bar.contextOk).
    # 테마 파일의 barColors 에 없으면 같은 역할의 색(colors)과 같다.
    # (Latte 는 밝은 배경에서 원색이 진하게 보여서, 바만 파스텔톤으로 따로 정해 둔다.)
    $script:BarColorRoles = @('contextOk', 'contextWarn', 'contextDanger', 'paceOk', 'paceWarn', 'paceDanger')

    # 색 깊이가 ansi16 일 때 역할마다 쓰는 글자색 코드(ESC[<코드>m).
    # 16색은 터미널이 가진 색을 그대로 쓰므로 flavor 와 상관없이 같다.
    #   30~37 = 기본 8색, 90~97 = 밝은 8색. 주황(peach)은 16색에 없어서 노랑으로 대신한다.
    $script:Ansi16Codes = @{
        folder        = 32   # green
        branch        = 33   # yellow
        model         = 35   # magenta  (mauve)
        effort        = 94   # 밝은 blue (lavender)
        contextOk     = 34   # blue
        contextWarn   = 33   # yellow   (peach 대신)
        contextDanger = 31   # red
        paceOk        = 32   # green
        paceWarn      = 33   # yellow
        paceDanger    = 31   # red
        muted         = 90   # 회색     (overlay1)
        separator     = 90   # 회색     (surface2)
        barEmpty      = 90   # 회색     (surface0)
        base          = 30   # 검정     (하이라이트 solid 의 글자색. 16색 배경 위에서 읽히는 색)
        # text 와 tint.<역할> 은 16색 코드가 없다. 16색에는 연한 색이 없어서 하이라이트 tint / tint-text 를
        # solid 로 바꿔 그리므로(Resolve-HighlightSettings) 이 두 색은 쓰이지 않는다.
    }

    # 역할 -> "그 색을 켜는 ESC 시퀀스". main 이 테마를 읽은 뒤에 채운다.
    # 비어 있는 동안에는(테마를 읽기 전, 테마 처리 실패) 모든 글자가 색 없이 나온다.
    $script:Colors = @{}
    # 역할 -> "그 색을 배경색으로 켜는 ESC 시퀀스". smooth 바의 빈 부분(트랙)과 하이라이트를 그릴 때 쓴다.
    # $script:Colors 와 같은 때에 채우고, 비어 있는 동안에는 배경색 없이 나온다.
    $script:BackColors = @{}

    # --- 색을 가르는 기준값 ------------------------------------------------------
    $script:ContextWarnPercent   = 70   # 컨텍스트가 이 값 이상이면 contextWarn(peach)
    $script:ContextDangerPercent = 90   # 컨텍스트가 이 값 이상이면 contextDanger(red)
    $script:PaceMarginPoints     = 10   # 사용률과 경과율의 차이가 이 값(%p) 이내면 "페이스대로"(yellow)
    $script:PaceDangerPercent    = 90   # 사용률이 이 값 이상이면 페이스와 상관없이 red
    # rate_limits 의 창 이름 -> 창 길이(초). 경과율을 계산할 때 쓴다.
    $script:WindowSeconds = @{ five_hour = 18000; seven_day = 604800 }

    # --- 바 ---------------------------------------------------------------------
    $script:BarDefaultWidth = 10   # 설정 bar.width 가 없거나 잘못됐을 때의 칸 수
    $script:BarMaxWidth     = 40   # 이보다 큰 bar.width 는 잘못된 값으로 본다
    # 바 모양(설정 bar.style)
    #   block  : (기본) 칸 단위로 채운다. 채운 칸과 빈 칸이 같은 글자이고 색으로만 나눈다.
    #            글자는 설정 bar.height 로 고른다(기본 3/4 높이 블록 U+2586). bar.filled / bar.empty 로 직접 줄 수도 있다.
    #            칸 높이를 다 채우지 않아서 윗줄과 붙어 보이지 않는다. 대신 칸 단위라 10칸이면 10% 단위로 찬다.
    #   smooth : 1/8칸 단위로 채운다. 빈 부분은 배경색(트랙)으로 그린다. 칸 높이를 꽉 채우고 양 끝은 각지다.
    #   round  : smooth 와 같은 바의 양 끝에 반원 마개를 붙인다(바가 2칸 길어진다).
    #            마개는 Powerline 글자(U+E0B6 / U+E0B4)라서, 이 글자를 그리지 못하는 터미널 / 글꼴에서는
    #            네모로 깨져 보인다. 그럴 때는 smooth 로 바꾼다.
    $script:BarStyleNames   = @('block', 'smooth', 'round')
    $script:BarDefaultStyle = 'block'    # 설정 bar.style 이 없거나 잘못됐을 때의 모양
    # 바 높이(설정 bar.height) -> block 모양에서 채운 칸과 빈 칸에 쓰는 글자.
    # smooth / round 는 1/8칸 부분 블록(U+2589~U+258F)이 꽉 찬 높이뿐이라 높이를 바꿀 수 없다(이 설정을 보지 않는다).
    # 설정 bar.filled / bar.empty 를 적었으면 그 글자가 이 표보다 우선한다.
    $script:BarHeightGlyphs = @{
        'full' = [char]::ConvertFromUtf32(0x2588)   # 꽉 찬 블록      (칸 높이 전부. 윗줄과 붙어 보일 수 있다)
        '3/4'  = [char]::ConvertFromUtf32(0x2586)   # 아래쪽 3/4 블록 (기본)
        '5/8'  = [char]::ConvertFromUtf32(0x2585)   # 아래쪽 5/8 블록
        '1/2'  = [char]::ConvertFromUtf32(0x2584)   # 아래쪽 1/2 블록
        'line' = [char]::ConvertFromUtf32(0x2501)   # 굵은 가로선     (칸 가운데의 선)
    }
    $script:BarDefaultHeight = '3/4'    # 설정 bar.height 가 없거나 잘못됐을 때의 높이

    # --- 모드 / 숨김 / 컨텍스트 경고 / 좁은 터미널 ---------------------------------
    $script:ModeEnvName   = 'CLAUDE_SL_MODE'   # 이 환경변수가 있으면 설정의 mode 보다 우선한다(프로젝트별 모드)
    $script:CtxHintDefault = 80                # 설정 thresholds.ctxHint 가 없거나 잘못됐을 때: 이 % 부터 '⚠ /compact'
    # 딸린 항목 -> 부모 항목. 부모 항목을 hide 로 숨기면 딸린 항목도 함께 숨긴다
    # (예: 5시간 사용량을 숨겼는데 그 리셋 시각만 남는 일이 없게).
    $script:ChildSegments = @{ tokens = 'context'; ctxhint = 'context'; reset5h = 'usage5h'; reset7d = 'usage7d' }
    # 좁은 터미널: Claude Code 는 터미널 너비를 환경변수 COLUMNS 로 넘기고, 줄 양옆에 여백을 둔다.
    # 줄이 (COLUMNS - 4) 칸보다 넓으면 끝이 '…' 로 잘리므로, 그보다 넓은 줄은 dropOrder 순서로 항목을 뺀다.
    $script:ColumnsMargin = 4
    $script:ShortBarsStep = 'shortbars'        # dropOrder 에서 "바를 줄이는 단계"의 이름(소문자로 비교)
    $script:ShortBarWidth = 5                  # 그 단계에서 줄이는 바의 칸 수
    $script:BarSegments   = @('context', 'usage5h', 'usage7d')   # 바가 들어 있는 항목(바를 줄이면 다시 그린다)
    # 화면에서 2칸을 차지하는 BMP 글자(정규식 문자 클래스). 서로게이트 쌍(이모지 대부분)은 UTF-16 길이가 이미 2라 따로 세지 않는다.
    #   한글 자모 / 한중일 기호·문자 / 한글 음절 / 호환 한자 / 세로쓰기·전각 글자, 그리고 이 스크립트가 쓰는 BMP 이모지(⏳ U+23F3, ⚡ U+26A1)
    $script:WideCharPattern = '[\u1100-\u115F\u2E80-\u303E\u3041-\u33FF\u3400-\u4DBF\u4E00-\u9FFF\uA000-\uA4CF\uAC00-\uD7A3\uF900-\uFAFF\uFE30-\uFE4F\uFF00-\uFF60\uFFE0-\uFFE6\u23F3\u26A1]'
    # 화면에서 칸을 차지하지 않는 글자: 결합 부호, 폭 없는 공백/연결자, 변형 선택자
    $script:ZeroWidthPattern = '[\u0300-\u036F\u200B-\u200F\uFE00-\uFE0F]'

    # --- 하이라이트 (폴더 / 브랜치 / 모델 / 계정 뒤의 배경색) ----------------------
    # 하이라이트를 붙이는 항목 -> 하이라이트 색을 정하는 역할(그 항목 글자의 역할 색).
    # effort 와 fast 는 모델 옆에 붙지만 하이라이트 밖에 둔다.
    $script:HighlightRoles = @{ folder = 'folder'; branch = 'branch'; model = 'model'; email = 'muted' }
    # 모양(설정 highlight.style)
    #   none      : (기본) 하이라이트 없음
    #   solid     : 배경 = 역할 색, 글자 = 바탕색(base)
    #   tint      : 배경 = 역할 색을 바탕색에 조금만 섞은 연한 색(tint.<역할>), 글자 = 역할 색
    #   tint-text : 배경 = tint 와 같음, 글자 = 일반 글자색(text)
    $script:HighlightStyleNames   = @('none', 'solid', 'tint', 'tint-text')
    $script:HighlightDefaultStyle = 'none'
    # tint 배경에서 역할 색이 차지하는 비율(%). 나머지는 바탕색(base)이다.
    $script:HighlightTintPercent = 22
    # 양 끝 모양(설정 highlight.shape)
    #   square      : 각진 네모. 마개 없이 배경 안쪽 양옆에 공백을 한 칸씩 둔다(어느 글꼴에서나 보인다).
    #   그 밖       : 양 끝에 마개 글자를 한 칸씩 붙인다(마개는 배경색과 같은 색의 글자로 그린다).
    #                 round / slanted / pointed 는 Powerline 글자라서, 이 글자가 없는 글꼴에서는 네모로 깨져 보인다.
    #                 round-plain 은 일반 유니코드 반원(U+25D6 / U+25D7)이라 Powerline 글꼴이 없어도 나오지만,
    #                 글꼴에 따라 배경과 높이가 어긋나 보일 수 있다.
    $script:HighlightShapeNames   = @('square', 'round', 'slanted', 'pointed', 'round-plain')
    $script:HighlightDefaultShape = 'round'
    # 모양 -> @(왼쪽 마개, 오른쪽 마개). square 는 마개가 없어서 표에 없다.
    $script:HighlightCaps = @{
        'round'       = @([char]::ConvertFromUtf32(0xE0B6), [char]::ConvertFromUtf32(0xE0B4))   # 반원
        'slanted'     = @([char]::ConvertFromUtf32(0xE0BA), [char]::ConvertFromUtf32(0xE0BC))   # 사선(평행사변형)
        'pointed'     = @([char]::ConvertFromUtf32(0xE0B2), [char]::ConvertFromUtf32(0xE0B0))   # 화살표 모양
        'round-plain' = @([char]::ConvertFromUtf32(0x25D6), [char]::ConvertFromUtf32(0x25D7))   # 일반 유니코드 반원
    }

    # --- 글리프: 소스에 직접 쓰지 않고 코드포인트로 만든다 -----------------------
    # 변형 선택자(U+FE0F)가 필요 없는 것만 쓴다(Windows Terminal 에서 폭이 어긋나지 않게).
    $script:Glyph = @{
        Folder    = [char]::ConvertFromUtf32(0x1F4C1)   # 폴더
        Branch    = [char]::ConvertFromUtf32(0x1F33F)   # 잎(브랜치)
        Model     = [char]::ConvertFromUtf32(0x1F916)   # 로봇
        Email     = [char]::ConvertFromUtf32(0x1F464)   # 사람
        Context   = [char]::ConvertFromUtf32(0x1F9E0)   # 뇌
        Usage5h   = [char]::ConvertFromUtf32(0x23F3)    # 모래시계
        Usage7d   = [char]::ConvertFromUtf32(0x1F4C6)   # 일력
        Cache     = [char]::ConvertFromUtf32(0x1F4BE)   # 디스켓
        Duration  = [char]::ConvertFromUtf32(0x1F552)   # 시계
        Date      = [char]::ConvertFromUtf32(0x1F4C5)   # 달력
        Fast      = [char]::ConvertFromUtf32(0x26A1)    # 번개
        Session   = [char]::ConvertFromUtf32(0x1F4AC)   # 말풍선
        Separator = [char]::ConvertFromUtf32(0x2502)    # 세로선
        Warning   = [char]::ConvertFromUtf32(0x26A0)    # 경고 표지 (컨텍스트 경고. 이모지가 아닌 1칸 기호로 쓴다: 변형 선택자 없음)
        Reset     = [char]::ConvertFromUtf32(0x21BB)    # 시계 방향 화살표 (리셋 시각 앞. 1칸 기호)
        BarFilled = [char]::ConvertFromUtf32(0x2588)    # 꽉 찬 블록 (smooth / round 모양에서 바의 꽉 찬 칸)
        BarCapLeft  = [char]::ConvertFromUtf32(0xE0B6)  # 왼쪽 반원 (round 모양일 때 바의 왼쪽 마개. Powerline 글자)
        BarCapRight = [char]::ConvertFromUtf32(0xE0B4)  # 오른쪽 반원 (round 모양일 때 바의 오른쪽 마개. Powerline 글자)
    }
    $script:SeparatorText = ' ' + $script:Glyph.Separator + ' '

    # --- 항목 이름 -> segment 함수 -------------------------------------------
    # 설정 파일의 줄 정의에는 왼쪽 이름을 쓴다.
    # 표에 없는 이름은 실행하지 않는다(설정 파일의 글자가 그대로 함수 이름이 되지 않게).
    $script:SegmentFunctions = @{
        folder   = 'Get-SegmentFolder'
        branch   = 'Get-SegmentBranch'
        model    = 'Get-SegmentModel'
        effort   = 'Get-SegmentEffort'
        fast     = 'Get-SegmentFast'
        email    = 'Get-SegmentEmail'
        context  = 'Get-SegmentContext'
        usage5h  = 'Get-SegmentUsage5h'
        usage7d  = 'Get-SegmentUsage7d'
        cache    = 'Get-SegmentCache'
        duration = 'Get-SegmentDuration'
        date     = 'Get-SegmentDate'
        session  = 'Get-SegmentSession'
        tokens   = 'Get-SegmentTokens'     # 컨텍스트 토큰 수 (context 뒤)
        ctxhint  = 'Get-SegmentCtxHint'    # 컨텍스트 경고 '⚠ /compact' (context 뒤)
        reset5h  = 'Get-SegmentReset5h'    # 5시간 리셋 시각 (usage5h 뒤)
        reset7d  = 'Get-SegmentReset7d'    # 7일 리셋 요일·시각 (usage7d 뒤)
    }

    # --- 실행 중 상태 ---------------------------------------------------------
    $script:ErrorLines = New-Object System.Collections.Generic.List[string]   # error.log 에 쓸 줄(끝에 한 번에 저장)
    $script:InputBytes = [byte[]]::new(0)   # stdin 원문 바이트
    $script:InputText  = ''                 # stdin 원문 문자열 (오류 대체 출력이 정규식으로 읽는다)
    $script:InputData  = $null              # 파싱된 stdin JSON
    $script:UseIcons   = $true              # 개인 설정 icons 가 "none" 이면 $false
}

# ============================================================================
# 1. 공통 유틸
# ============================================================================

function Add-ErrorLog {
    # 오류 한 건을 메모리에 모아 둔다. 파일에는 끝날 때 Save-ErrorLog 가 한 번에 쓴다.
    # $Source      : 어디서 났는지 (예: 'main', 'config', 'segment:branch')
    # $ErrorObject : catch 블록의 $_ (ErrorRecord) 또는 메시지 문자열
    param([string]$Source, $ErrorObject)
    try {
        $message = ''
        $lineInfo = ''
        if ($ErrorObject -is [System.Management.Automation.ErrorRecord]) {
            if ($null -ne $ErrorObject.Exception) { $message = [string]$ErrorObject.Exception.Message }
            if ($null -ne $ErrorObject.InvocationInfo) {
                $lineInfo = ' (line ' + [string]$ErrorObject.InvocationInfo.ScriptLineNumber + ')'
            }
        } else {
            $message = [string]$ErrorObject
        }
        # 한 건이 한 줄이 되도록 줄바꿈과 연속 공백을 정리하고, 너무 길면 자른다.
        $message = ([regex]::Replace($message, '\s+', ' ')).Trim()
        if ($message.Length -gt 300) { $message = $message.Substring(0, 300) }
        # 날짜 형식의 구분자가 로캘에 따라 바뀌지 않도록 InvariantCulture 를 지정한다.
        $stamp = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
        $script:ErrorLines.Add($stamp + ' [' + $Source + '] ' + $message + $lineInfo)
    } catch {
        # 로그를 남기다 난 오류 때문에 상태줄이 죽으면 안 되므로 무시한다.
    }
}

function Get-Field {
    # 객체에서 이름으로 값을 하나 꺼낸다. 없으면 $null.
    # ConvertFrom-Json 결과(PSCustomObject)와 해시테이블(내장 기본값)을 같은 방식으로 다룬다.
    # StrictMode 에서 없는 속성을 $obj.name 으로 읽으면 예외가 나므로 반드시 이 함수를 쓴다.
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-JsonValue {
    # 'context_window.used_percentage' 처럼 점으로 이은 경로를 따라 값을 꺼낸다.
    # 중간에 없는 키나 null 이 있으면 $null 을 돌려준다.
    param($Object, [string]$Path)
    $current = $Object
    foreach ($name in $Path.Split('.')) {
        $current = Get-Field $current $name
        if ($null -eq $current) { return $null }
    }
    return $current
}

function ConvertTo-Number {
    # 값을 double 로 바꾼다. 숫자로 볼 수 없으면 $null.
    # ConvertFrom-Json 이 돌려주는 숫자 타입은 5.1(Int32/Decimal)과 7(Int64/Double)이 달라서
    # 계산 전에 항상 이 함수로 double 로 통일한다.
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [bool]) { return $null }
    $number = 0.0
    if ($Value -is [string]) {
        # 문자열은 로캘과 무관하게 해석한다(소수점은 항상 '.').
        $style = [System.Globalization.NumberStyles]::Float
        $culture = [System.Globalization.CultureInfo]::InvariantCulture
        if (-not [double]::TryParse($Value, $style, $culture, [ref]$number)) { return $null }
    } else {
        try { $number = [double]$Value } catch { return $null }
    }
    if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { return $null }
    return $number
}

function Format-Percent {
    # 0~100 범위의 값을 '42%' 형태로 만든다. 소수는 반올림한다(0.5 는 올림).
    param([double]$Value)
    if ($Value -lt 0) { $Value = 0 }
    if ($Value -gt 999) { $Value = 999 }
    $rounded = [math]::Round($Value, [System.MidpointRounding]::AwayFromZero)
    return ([string][int]$rounded + '%')
}

function ConvertFrom-JsonStringBody {
    # 정규식으로 잘라낸 JSON 문자열(따옴표 안쪽)의 이스케이프를 푼다. 예: C:\\work -> C:\work
    # 이스케이프가 없으면 그대로 돌려주고, 풀다가 실패해도 원문을 돌려준다.
    param([string]$Body)
    if ($Body.IndexOf([char]'\') -lt 0) { return $Body }
    try {
        $wrapped = ConvertFrom-Json -InputObject ('{"v":"' + $Body + '"}')
        return [string]$wrapped.v
    } catch {
        return $Body
    }
}

function Find-JsonString {
    # JSON 원문에서 "키": "값" 을 정규식으로 찾아 값을 돌려준다. 못 찾으면 빈 문자열.
    # ConvertFrom-Json 으로 읽을 수 없는 JSON(깨진 stdin, ~/.claude.json)에만 쓴다.
    # $Prefix 는 키 앞에 와야 하는 정규식 조각이다(특정 객체 안의 키만 찾을 때).
    param([string]$Text, [string]$Key, [string]$Prefix = '')
    $pattern = $Prefix + '"' + [regex]::Escape($Key) + '"\s*:\s*"((?:[^"\\]|\\.)*)"'
    $match = [regex]::Match($Text, $pattern)
    if (-not $match.Success) { return '' }
    return (ConvertFrom-JsonStringBody $match.Groups[1].Value)
}

function Get-LeafName {
    # 경로의 마지막 폴더 이름을 돌려준다.
    # Windows 경로(\)와 macOS 경로(/)가 어느 OS 에서 들어와도 같은 결과가 나오도록 직접 자른다.
    param([string]$Path)
    $separators = [char[]]@('/', '\')
    $trimmed = $Path.TrimEnd($separators)
    if ($trimmed.Length -eq 0) { return $Path }     # '/' 처럼 구분자만 있는 경로
    $index = $trimmed.LastIndexOfAny($separators)
    if ($index -lt 0) { return $trimmed }
    return $trimmed.Substring($index + 1)
}

function Get-HomeDir {
    # 홈 폴더. 테스트에서는 CLAUDE_SL_HOME 으로 바꿔서 실제 홈을 건드리지 않는다.
    $override = $env:CLAUDE_SL_HOME
    if (-not [string]::IsNullOrEmpty($override)) { return $override }
    return $HOME
}

function Get-Now {
    # 현재 시각(로컬). 테스트에서는 CLAUDE_SL_NOW(Unix epoch 초)로 고정한다.
    $seconds = ConvertTo-Number $env:CLAUDE_SL_NOW
    if ($null -ne $seconds) {
        $epoch = [DateTime]::new(1970, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
        return $epoch.AddSeconds($seconds).ToLocalTime()
    }
    return [DateTime]::Now
}

# ============================================================================
# 2. 입력
# ============================================================================

function Read-StdinBytes {
    # stdin 을 바이트 그대로 읽는다.
    # $input 이나 [Console]::In 은 콘솔 입력 코드페이지(한국어 Windows 는 CP949)로 해석해서
    # UTF-8 로 들어온 한글 경로가 깨진다. 그래서 원시 스트림을 읽고 직접 UTF-8 로 푼다.
    # 사람이 터미널에서 그냥 실행한 경우(stdin 이 리다이렉트되지 않음)에는 입력을 기다리며
    # 멈추지 않도록 바로 빈 입력으로 처리한다.
    if (-not [Console]::IsInputRedirected) { return ,([byte[]]::new(0)) }
    $stream = [Console]::OpenStandardInput()
    $buffer = New-Object System.IO.MemoryStream
    $stream.CopyTo($buffer)
    # 배열이 함수 반환 중에 풀리지 않도록 쉼표 연산자로 감싼다.
    return ,($buffer.ToArray())
}

function ConvertTo-InputText {
    # stdin 바이트를 UTF-8 문자열로 바꾼다. 맨 앞에 BOM 이 있으면 뺀다.
    param([byte[]]$Bytes)
    if ($null -eq $Bytes -or $Bytes.Length -eq 0) { return '' }
    $offset = 0
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { $offset = 3 }
    return $script:Utf8NoBom.GetString($Bytes, $offset, $Bytes.Length - $offset)
}

function ConvertFrom-InputJson {
    # stdin 문자열을 JSON 객체로 파싱한다. 비었거나 객체가 아니면 예외를 던진다.
    # (예외는 main 이 받아서 오류 대체 출력으로 넘긴다.)
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { throw 'stdin is empty' }
    $parsed = ConvertFrom-Json -InputObject $Text
    if ($parsed -isnot [System.Management.Automation.PSCustomObject]) { throw 'stdin JSON is not an object' }
    return $parsed
}

function Save-InputDump {
    # CLAUDE_SL_DUMP=1 이면 마지막 stdin 을 바이트 그대로 파일에 남긴다(실제 JSON 샘플 수집용).
    # 파싱하기 전에 저장하므로 깨진 입력도 그대로 남는다.
    param([byte[]]$Bytes, [string]$DataDir)
    if ($env:CLAUDE_SL_DUMP -ne '1') { return }
    try {
        if (-not [System.IO.Directory]::Exists($DataDir)) { [void][System.IO.Directory]::CreateDirectory($DataDir) }
        [System.IO.File]::WriteAllBytes((Join-Path $DataDir 'last-input.json'), $Bytes)
    } catch {
        Add-ErrorLog 'dump' $_
    }
}

# ============================================================================
# 3. 설정 로딩
# ============================================================================
# 우선순위(뒤가 앞을 덮어쓴다):
#   내장 기본값  <-  config.default.json (이 스크립트 옆)  <-  ~/.claude/jin-claude-statusline.json
# 파일이 없거나 깨졌으면 그 파일만 건너뛰므로, 최악의 경우에도 내장 기본값(Default 모드)으로 그린다.
# 모드만은 환경변수 CLAUDE_SL_MODE 가 이 모든 것보다 우선한다(Resolve-Layout).

function Get-BuiltinSettings {
    # 설정 파일을 하나도 못 읽었을 때 쓰는 내장 기본값. Default 모드의 줄 배치만 가진다.
    # config.default.json 의 같은 키와 같은 내용이어야 한다(테스트가 두 출력을 비교한다).
    #
    # theme      : auto / latte / frappe / macchiato / mocha
    # colorDepth : truecolor(24비트) / ansi16(16색 폴백)
    # bar        : 바의 모양(block / smooth / round), 높이(block 만. full / 3/4 / 5/8 / 1/2 / line), 칸 수.
    #              bar.filled / bar.empty (block 의 글자 직접 지정)는 기본값에 두지 않는다. 적으면 높이보다 우선한다.
    # highlight  : 폴더 / 브랜치 / 모델 / 계정 뒤의 배경색. 모양(none / solid / tint / tint-text)과
    #              양 끝 모양(square / round / slanted / pointed / round-plain)
    # hide       : 모든 모드에서 뺄 항목 이름 목록 (기본은 비어 있음 = 전부 표시)
    # thresholds.ctxHint : 컨텍스트 사용률이 이 % 이상이면 '⚠ /compact' (ctxhint 항목)
    # dropOrder  : 줄이 터미널보다 넓을 때 빼는 순서. 항목 이름 또는 shortBars(바를 5칸으로)
    # modes.<모드>.bars  : 그 모드에서 컨텍스트 / 사용량 바를 그릴지 (Compact 만 false)
    # modes.<모드>.short : 짧게 표시할지 (Compact 만 true: 모델 첫 단어, 컨텍스트 라벨 없음)
    # modes.<모드>.lines : 줄 정의. 한 줄은 항목 이름의 목록이고 '|' 는 구분자를 넣는 자리다.
    #                      '|' 없이 이어 쓴 항목은 한 묶음이 되어 공백으로만 띄운다.
    return @{
        mode       = 'default'
        icons      = 'emoji'
        theme      = 'auto'
        colorDepth = 'truecolor'
        hide       = @()
        thresholds = @{ ctxHint = $script:CtxHintDefault }
        dropOrder  = @('session', 'duration', 'date', 'cache', 'email', 'effort', 'fast', 'tokens', 'shortBars', 'reset5h', 'reset7d')
        bar        = @{
            style  = $script:BarDefaultStyle
            height = $script:BarDefaultHeight
            width  = $script:BarDefaultWidth
        }
        highlight  = @{
            style = $script:HighlightDefaultStyle
            shape = $script:HighlightDefaultShape
        }
        modes = @{
            default = @{
                bars  = $true
                lines = @(
                    @('folder', '|', 'branch', '|', 'model', 'effort', 'fast', '|', 'email'),
                    @('context', 'ctxhint', '|', 'usage5h', '|', 'usage7d')
                )
            }
        }
    }
}

function Merge-SettingsFile {
    # JSON 설정 파일을 읽어 최상위 키 단위로 $Target 에 덮어쓴다.
    # -Required 는 "있어야 하는 파일"이라는 뜻이다. 없으면 로그를 남긴다.
    # (개인 설정 파일은 setup 전에는 없는 것이 정상이므로 -Required 없이 부른다.)
    param([hashtable]$Target, [string]$Path, [switch]$Required)
    try {
        if (-not [System.IO.File]::Exists($Path)) {
            if ($Required) { Add-ErrorLog 'config' ('file not found: ' + $Path) }
            return
        }
        # ReadAllText 는 파일 앞의 BOM 을 알아서 떼어 준다(메모장으로 저장한 설정도 읽힌다).
        $text = [System.IO.File]::ReadAllText($Path, $script:Utf8NoBom)
        $parsed = ConvertFrom-Json -InputObject $text
        if ($parsed -isnot [System.Management.Automation.PSCustomObject]) { throw 'top-level JSON value is not an object' }
        foreach ($property in $parsed.PSObject.Properties) { $Target[$property.Name] = $property.Value }
    } catch {
        Add-ErrorLog 'config' ('cannot read ' + $Path + ': ' + [string]$_.Exception.Message)
    }
}

function Get-Settings {
    # 세 단계를 합친 설정(해시테이블)을 돌려준다.
    param([string]$HomeDir)
    $settings = Get-BuiltinSettings
    Merge-SettingsFile $settings (Join-Path $PSScriptRoot 'config.default.json') -Required
    Merge-SettingsFile $settings (Join-Path (Join-Path $HomeDir '.claude') ($script:AppName + '.json'))
    return $settings
}

function Resolve-Layout {
    # 설정에서 모드 이름과 그 모드의 줄 정의, 바를 그릴지, 짧게 표시할지를 꺼낸다.
    # 반환: @{ Mode = 'default'; Lines = <줄 정의의 배열>; ShowBars = $true; Short = $false }
    #
    # 모드를 정하는 순서(앞이 우선):
    #   1. 환경변수 CLAUDE_SL_MODE  (프로젝트 .claude/settings.json 의 env 에 넣어 프로젝트마다 다르게 쓸 수 있다)
    #   2. 설정의 mode              (개인 설정 -> config.default.json -> 내장 기본값 순으로 합쳐진 값)
    # 환경변수 값이 잘못됐으면 로그를 남기고 설정의 mode 를 쓴다.
    param([hashtable]$Settings)

    $mode = ([string](Get-Field $Settings 'mode')).Trim().ToLowerInvariant()
    if ($script:ModeNames -notcontains $mode) {
        Add-ErrorLog 'config' ('unknown mode "' + $mode + '", using "default"')
        $mode = 'default'
    }
    $envMode = ([string][Environment]::GetEnvironmentVariable($script:ModeEnvName)).Trim().ToLowerInvariant()
    if ($envMode.Length -gt 0) {
        if ($script:ModeNames -contains $envMode) {
            $mode = $envMode
        } else {
            Add-ErrorLog 'config' ('unknown ' + $script:ModeEnvName + ' "' + $envMode + '", using "' + $mode + '"')
        }
    }
    $modeConfig = Get-Field (Get-Field $Settings 'modes') $mode

    # 이 모드의 줄 정의를 모은다.
    #   - @( ) 로 감싸야 줄이 하나뿐인 모드(Compact)도 "줄의 배열"로 다뤄진다.
    #   - 모드나 lines 가 없으면 Get-Field 가 $null 을 돌려주고 @($null) 은 원소가 1개인 배열이 된다.
    #     그래서 개수를 세기 전에 $null 을 걸러 낸다.
    $lines = New-Object System.Collections.Generic.List[object]
    foreach ($line in @(Get-Field $modeConfig 'lines')) {
        if ($null -ne $line) { $lines.Add($line) }
    }
    if ($lines.Count -eq 0) {
        # 이 모드의 줄 정의가 없다(config.default.json 을 못 읽은 경우 등) -> 내장 Default 배치
        Add-ErrorLog 'config' ('mode "' + $mode + '" has no line layout, using the built-in default layout')
        $builtin = Get-BuiltinSettings
        $mode = 'default'
        $modeConfig = $builtin['modes']['default']
        $lines.AddRange(@($modeConfig['lines']))
    }

    # bars: 이 모드에서 컨텍스트 / 사용량 바를 그릴지.
    # false 라고 적은 모드(Compact)만 끈다. 키가 없으면 그린다.
    $showBars = ((Get-Field $modeConfig 'bars') -ne $false)

    # short: 이 모드에서 짧게 표시할지 (Compact 만 true).
    #   모델명은 첫 단어만(Opus 5.5 -> Opus), 컨텍스트는 'Context' 라벨 없이 아이콘과 % 만.
    # true 라고 적은 모드만 켠다. 키가 없으면 끈다.
    $short = ((Get-Field $modeConfig 'short') -eq $true)

    return @{ Mode = $mode; Lines = $lines.ToArray(); ShowBars = $showBars; Short = $short }
}

function Resolve-BarSettings {
    # 설정의 bar (모양, 높이, 칸 수, 글리프)를 읽는다.
    # 값이 없거나 잘못됐으면 기본값(block, 3/4 높이, 10칸)을 쓴다.
    # 반환: @{ Style = 'block' / 'smooth' / 'round'; Width = <칸 수>; Filled = <채운 칸 글자>; Empty = <빈 칸 글자> }
    #       Filled / Empty 는 block 모양에서만 쓴다. bar.filled / bar.empty 를 적었으면 그 글자,
    #       적지 않았으면 bar.height 에 맞는 글자($script:BarHeightGlyphs)다.
    param([hashtable]$Settings)
    $bar = Get-Field $Settings 'bar'

    # 모양: block / smooth / round. 적지 않았으면 기본값, 모르는 값이면 로그를 남기고 기본값.
    $style = $script:BarDefaultStyle
    $rawStyle = ([string](Get-Field $bar 'style')).Trim().ToLowerInvariant()
    if ($rawStyle.Length -gt 0) {
        if ($script:BarStyleNames -contains $rawStyle) {
            $style = $rawStyle
        } else {
            Add-ErrorLog 'config' ('unknown bar.style "' + $rawStyle + '", using "' + $script:BarDefaultStyle + '"')
        }
    }

    # 칸 수: 1 ~ BarMaxWidth 사이의 정수만 받는다.
    $width = $script:BarDefaultWidth
    $rawWidth = Get-Field $bar 'width'
    if ($null -ne $rawWidth) {
        $number = ConvertTo-Number $rawWidth
        if ($null -ne $number -and $number -ge 1 -and $number -le $script:BarMaxWidth -and $number -eq [math]::Floor($number)) {
            $width = [int]$number
        } else {
            Add-ErrorLog 'config' ('invalid bar.width "' + [string]$rawWidth + '", using ' + [string]$script:BarDefaultWidth)
        }
    }

    # 높이: full / 3/4 / 5/8 / 1/2 / line. 적지 않았으면 기본값, 모르는 값이면 로그를 남기고 기본값.
    $height = $script:BarDefaultHeight
    $rawHeight = ([string](Get-Field $bar 'height')).Trim().ToLowerInvariant()
    if ($rawHeight.Length -gt 0) {
        if ($script:BarHeightGlyphs.ContainsKey($rawHeight)) {
            $height = $rawHeight
        } else {
            Add-ErrorLog 'config' ('unknown bar.height "' + $rawHeight + '", using "' + $script:BarDefaultHeight + '"')
        }
    }
    $heightGlyph = [string]$script:BarHeightGlyphs[$height]

    # 글리프: 비어 있으면 높이에 맞는 글자. (개인 설정에서 bar 를 일부만 적어도 나머지는 기본값이 된다.)
    $filled = [string](Get-Field $bar 'filled')
    if ($filled.Length -eq 0) { $filled = $heightGlyph }
    $empty = [string](Get-Field $bar 'empty')
    if ($empty.Length -eq 0) { $empty = $heightGlyph }

    return @{ Style = $style; Width = $width; Filled = $filled; Empty = $empty }
}

function Resolve-HighlightSettings {
    # 설정의 highlight (모양, 양 끝 모양)를 읽는다. 값이 없거나 잘못됐으면 기본값(none, round)을 쓴다.
    # 색 깊이가 ansi16 이면 tint / tint-text 를 solid 로 바꾼다(16색으로는 연한 배경색을 만들 수 없다).
    # 반환: @{ Style = 'none' / 'solid' / 'tint' / 'tint-text'; Shape = 'square' / 'round' / 'slanted' / 'pointed' / 'round-plain' }
    param([hashtable]$Settings, [string]$ColorDepth)
    $highlight = Get-Field $Settings 'highlight'

    $style = $script:HighlightDefaultStyle
    $rawStyle = ([string](Get-Field $highlight 'style')).Trim().ToLowerInvariant()
    if ($rawStyle.Length -gt 0) {
        if ($script:HighlightStyleNames -contains $rawStyle) {
            $style = $rawStyle
        } else {
            Add-ErrorLog 'config' ('unknown highlight.style "' + $rawStyle + '", using "' + $script:HighlightDefaultStyle + '"')
        }
    }

    $shape = $script:HighlightDefaultShape
    $rawShape = ([string](Get-Field $highlight 'shape')).Trim().ToLowerInvariant()
    if ($rawShape.Length -gt 0) {
        if ($script:HighlightShapeNames -contains $rawShape) {
            $shape = $rawShape
        } else {
            Add-ErrorLog 'config' ('unknown highlight.shape "' + $rawShape + '", using "' + $script:HighlightDefaultShape + '"')
        }
    }

    if ($ColorDepth -eq 'ansi16' -and $style -ne 'none') { $style = 'solid' }
    return @{ Style = $style; Shape = $shape }
}

function ConvertTo-NameList {
    # 설정의 이름 목록(hide, dropOrder)을 소문자 이름의 List 로 바꾼다. 빈 값은 건너뛴다.
    # 목록 대신 이름 하나를 문자열로 적은 경우("hide": "email")도 받아 준다.
    param($Value)
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Value)) {
        if ($null -eq $item) { continue }
        $name = ([string]$item).Trim().ToLowerInvariant()
        if ($name.Length -gt 0) { $names.Add($name) }
    }
    return ,$names
}

function Resolve-HiddenItems {
    # 설정의 hide (모든 모드에서 뺄 항목 이름 목록)를 읽는다.
    # 반환: @{ <항목 이름> = $true } 꼴의 해시테이블. 줄 정의의 항목 이름과 같은 소문자 이름이다.
    #   - 모르는 이름은 로그 한 줄을 남기고 무시한다.
    #   - 부모 항목을 숨기면 딸린 항목($script:ChildSegments)도 숨긴다.
    param([hashtable]$Settings)
    $hidden = @{}
    $unknown = New-Object System.Collections.Generic.List[string]
    foreach ($name in (ConvertTo-NameList (Get-Field $Settings 'hide'))) {
        if ($script:SegmentFunctions.ContainsKey($name)) { $hidden[$name] = $true } else { $unknown.Add($name) }
    }
    if ($unknown.Count -gt 0) {
        Add-ErrorLog 'config' ('unknown items in hide: ' + ($unknown -join ', ') + ' (ignored)')
    }
    foreach ($child in $script:ChildSegments.Keys) {
        if ($hidden.ContainsKey($script:ChildSegments[$child])) { $hidden[$child] = $true }
    }
    return $hidden
}

function Resolve-CtxHint {
    # 설정의 thresholds.ctxHint: 컨텍스트 사용률이 이 값(%) 이상이면 '⚠ /compact' 를 붙인다.
    # 1~100 사이의 숫자만 받는다. 없으면 기본값(80), 잘못된 값이면 로그를 남기고 기본값.
    param([hashtable]$Settings)
    $raw = Get-Field (Get-Field $Settings 'thresholds') 'ctxHint'
    if ($null -eq $raw) { return [double]$script:CtxHintDefault }
    $number = ConvertTo-Number $raw
    if ($null -ne $number -and $number -ge 1 -and $number -le 100) { return [double]$number }
    Add-ErrorLog 'config' ('invalid thresholds.ctxHint "' + [string]$raw + '", using ' + [string]$script:CtxHintDefault)
    return [double]$script:CtxHintDefault
}

function Resolve-DropOrder {
    # 설정의 dropOrder: 줄이 터미널보다 넓을 때 빼는 순서. 항목 이름이거나 'shortBars'(바를 5칸으로 줄이기)다.
    # 반환: 소문자 이름의 List. 모르는 이름은 로그 한 줄을 남기고 뺀다.
    param([hashtable]$Settings)
    $order = New-Object System.Collections.Generic.List[string]
    $unknown = New-Object System.Collections.Generic.List[string]
    foreach ($name in (ConvertTo-NameList (Get-Field $Settings 'dropOrder'))) {
        if ($name -eq $script:ShortBarsStep -or $script:SegmentFunctions.ContainsKey($name)) { $order.Add($name) } else { $unknown.Add($name) }
    }
    if ($unknown.Count -gt 0) {
        Add-ErrorLog 'config' ('unknown items in dropOrder: ' + ($unknown -join ', ') + ' (ignored)')
    }
    return ,$order
}

function Get-WidthLimit {
    # 한 줄이 넘지 않아야 하는 폭: 환경변수 COLUMNS(Claude Code 가 넘겨주는 터미널 너비) - 4.
    # COLUMNS 가 없거나 숫자가 아니면(사람이 직접 실행한 경우 등) $null 을 돌려주고, 그때는 항목을 빼지 않는다.
    $columns = 0
    if (-not [int]::TryParse(([string]$env:COLUMNS).Trim(), [ref]$columns)) { return $null }
    if ($columns -le $script:ColumnsMargin) { return $null }
    return ($columns - $script:ColumnsMargin)
}

function Measure-DisplayWidth {
    # 문자열이 터미널에서 차지하는 칸 수. ESC 시퀀스는 0칸이다.
    #   기본은 UTF-16 글자 하나당 1칸. 서로게이트 쌍(📁 같은 이모지 대부분)은 UTF-16 으로 2글자라 저절로 2칸이 된다.
    #   한글 / 한자 / 전각 글자와 BMP 이모지(⏳ ⚡)는 1칸을 더하고($script:WideCharPattern),
    #   결합 부호 / 변형 선택자처럼 폭이 없는 글자는 1칸을 뺀다($script:ZeroWidthPattern).
    # 상태줄에 나올 수 있는 글자를 기준으로 한 근사값이다(모든 유니코드의 폭을 다루지는 않는다).
    param([string]$Text)
    $plain = [regex]::Replace($Text, [regex]::Escape($script:Esc) + '\[[0-9;]*m', '')
    $wide = [regex]::Matches($plain, $script:WideCharPattern).Count
    $zero = [regex]::Matches($plain, $script:ZeroWidthPattern).Count
    return ($plain.Length + $wide - $zero)
}

# ============================================================================
# 3-1. 테마와 색
# ============================================================================
# 테마 파일(palettes/<flavor>.json)은 "역할 -> 색(hex)" 표다. 이 스크립트는 색 이름을 모르고 역할만 안다.
# 그래서 flavor 를 바꾸거나 색을 조정해도 스크립트는 고칠 필요가 없다.
#
#   역할            Catppuccin 색      쓰는 곳
#   folder          green              폴더명
#   branch          yellow             git 브랜치
#   model           mauve              모델명
#   effort          lavender           effort (아이콘을 껐을 때의 'fast' 글자도)
#   contextOk       blue               컨텍스트 바와 % (70% 미만)
#   contextWarn     peach              컨텍스트 바와 % (70% 이상)
#   contextDanger   red                컨텍스트 바와 % (90% 이상)
#   paceOk          green              사용량 바와 % (시간 대비 덜 씀)
#   paceWarn        yellow             사용량 바와 % (시간과 비슷하게 씀)
#   paceDanger      red                사용량 바와 % (시간보다 앞서 씀, 또는 90% 이상)
#   muted           overlay1           계정 이메일, loading..
#   separator       surface2           구분자(세로선)
#   barEmpty        surface0           바의 빈 부분(트랙). 눈에 덜 띄도록 바탕색에 가까운 surface0 을 쓴다.
#   text            text               하이라이트 tint-text 의 글자색(일반 글자색)
#   base            base               하이라이트 solid 의 글자색(바탕색), tint 배경을 만들 때 섞는 색
#
# 하이라이트 tint / tint-text 의 배경은 테마 파일에 적지 않고 계산한다:
#   tint.<역할> = 역할 색 22% + base 78%   (역할은 folder / branch / model / muted)
#
# 바의 채운 부분은 % 글자와 같은 역할 색을 쓰되, 테마 파일의 barColors 로 바만 다른 색을 줄 수 있다.
#   "barColors": { "contextOk": "#7ca5f5", ... }   (역할은 $script:BarColorRoles 의 6개)
#   Latte 는 이것으로 바를 파스텔톤으로 그린다(원색과 바탕색 #eff1f5 를 55:45 로 섞은 색).
#   Frappe / Macchiato / Mocha 는 원래 색이 파스텔톤이라 barColors 를 두지 않는다.
#
# 표에 없는 글자(Context / 5h / 7d 라벨, 캐시, 세션 시간, 날짜, 세션 이름)는 색을 입히지 않는다.
# 그런 글자는 터미널의 기본 글자색으로 나온다.

function Get-BuiltinThemeColors {
    # 내장 기본 색: Catppuccin Mocha. palettes/mocha.json 과 같은 값이다.
    # 테마 파일이 없거나 깨졌을 때, 그리고 테마 파일에 빠진 역할이 있을 때 이 값을 쓴다.
    return @{
        folder        = '#a6e3a1'   # green
        branch        = '#f9e2af'   # yellow
        model         = '#cba6f7'   # mauve
        effort        = '#b4befe'   # lavender
        contextOk     = '#89b4fa'   # blue
        contextWarn   = '#fab387'   # peach
        contextDanger = '#f38ba8'   # red
        paceOk        = '#a6e3a1'   # green
        paceWarn      = '#f9e2af'   # yellow
        paceDanger    = '#f38ba8'   # red
        muted         = '#7f849c'   # overlay1
        separator     = '#585b70'   # surface2
        barEmpty      = '#313244'   # surface0
        text          = '#cdd6f4'   # text
        base          = '#1e1e2e'   # base
    }
}

function Get-MixedColor {
    # 두 색(#rrggbb)을 섞는다. $Percent 는 $First 가 차지하는 비율(%)이고 나머지는 $Second 다.
    # 채널마다 정수로 계산하고 반올림한다(0.5 는 올림). 소수 연산을 쓰지 않아 엔진이 달라도 결과가 같다.
    param([string]$First, [string]$Second, [int]$Percent)
    $channels = foreach ($offset in @(1, 3, 5)) {
        $a = [Convert]::ToInt32($First.Substring($offset, 2), 16)
        $b = [Convert]::ToInt32($Second.Substring($offset, 2), 16)
        '{0:x2}' -f [int][math]::Floor((($a * $Percent) + ($b * (100 - $Percent)) + 50) / 100)
    }
    return ('#' + ($channels -join ''))
}

function Get-ClaudeThemeSetting {
    # Claude Code 의 /theme 설정값(dark, light, light-daltonized, dark-ansi, auto, custom:... )을 읽는다.
    # 못 읽으면 빈 문자열. 두 파일 모두 읽기만 하고 쓰지 않는다.
    param([string]$HomeDir)

    # 1) ~/.claude/settings.json 의 최상위 theme (지금 버전의 Claude Code 가 저장하는 곳)
    try {
        $path = Join-Path (Join-Path $HomeDir '.claude') 'settings.json'
        if ([System.IO.File]::Exists($path)) {
            $parsed = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($path, $script:Utf8NoBom))
            $value = ([string](Get-Field $parsed 'theme')).Trim()
            if ($value.Length -gt 0) { return $value }
        }
    } catch {
        # settings.json 을 못 읽으면(깨진 JSON 등) 다음 위치를 본다.
    }

    # 2) ~/.claude.json 의 theme (예전 버전이 저장하던 곳).
    #    이 파일은 ConvertFrom-Json 으로 읽을 수 없어서(Get-AccountEmail 의 설명 참고) 정규식으로 찾는다.
    try {
        return (Find-JsonString (Read-AccountFile $HomeDir) 'theme').Trim()
    } catch {
        return ''
    }
}

function Resolve-ThemeName {
    # 설정의 theme (auto / latte / frappe / macchiato / mocha) 에서 실제로 쓸 flavor 이름을 정한다.
    param([hashtable]$Settings, [string]$HomeDir)
    $name = ([string](Get-Field $Settings 'theme')).Trim().ToLowerInvariant()
    if ($name -ne 'auto' -and $script:ThemeNames -notcontains $name) {
        Add-ErrorLog 'config' ('unknown theme "' + $name + '", using "auto"')
        $name = 'auto'
    }
    if ($name -ne 'auto') { return $name }

    # auto: Claude Code 테마가 라이트 계열(light, light-daltonized, light-ansi)이면 Latte.
    #       다크 계열이거나, 터미널을 따라가는 auto / custom 테마이거나, 설정을 못 읽었으면 Mocha.
    $claudeTheme = (Get-ClaudeThemeSetting $HomeDir).ToLowerInvariant()
    if ($claudeTheme.StartsWith('light', [System.StringComparison]::Ordinal)) { return 'latte' }
    return 'mocha'
}

function Resolve-ColorDepth {
    # 설정의 colorDepth: truecolor(24비트, 기본) 또는 ansi16(색이 깨지는 터미널용 16색 폴백).
    param([hashtable]$Settings)
    $depth = ([string](Get-Field $Settings 'colorDepth')).Trim().ToLowerInvariant()
    if ($depth -ne 'truecolor' -and $depth -ne 'ansi16') {
        Add-ErrorLog 'config' ('unknown colorDepth "' + $depth + '", using "truecolor"')
        $depth = 'truecolor'
    }
    return $depth
}

function Get-ThemeColors {
    # flavor 의 역할별 색(hex)을 돌려준다.
    # 내장 Mocha 에서 시작해 palettes/<flavor>.json 에 있는 역할만 덮어쓴다.
    #   - 파일이 없거나 깨졌으면 로그를 남기고 내장 Mocha 를 그대로 쓴다.
    #   - 파일에 빠졌거나 형식(#rrggbb)이 틀린 역할은 내장 Mocha 색으로 남는다(로그 한 줄).
    # 반환하는 표에는 바의 채운 부분 색 'bar.<역할>' 6개도 들어 있다($script:BarColorRoles).
    #   - 테마 파일의 barColors 에 있으면 그 색, 없으면 같은 역할의 색과 같다.
    #   - barColors 에 모르는 역할이나 형식이 틀린 색이 있으면 그 항목만 무시한다(로그 한 줄).
    # 하이라이트의 연한 배경색 'tint.<역할>' 4개도 들어 있다($script:HighlightRoles).
    param([string]$ThemeName)
    $colors = Get-BuiltinThemeColors
    $barColors = @{}    # 역할 -> hex (테마 파일의 barColors 중 올바른 것만)
    $path = Join-Path (Join-Path $PSScriptRoot 'palettes') ($ThemeName + '.json')
    try {
        if (-not [System.IO.File]::Exists($path)) { throw 'file not found' }
        $parsed = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($path, $script:Utf8NoBom))
        $fileColors = Get-Field $parsed 'colors'
        if ($null -eq $fileColors) { throw '"colors" is missing' }

        $skipped = New-Object System.Collections.Generic.List[string]
        # @( ) 로 키 목록을 복사해 둔다(돌면서 같은 해시테이블의 값을 바꾸기 때문).
        foreach ($role in @($colors.Keys)) {
            $hex = ([string](Get-Field $fileColors $role)).Trim()
            if ($hex -match '^#[0-9A-Fa-f]{6}$') { $colors[$role] = $hex } else { $skipped.Add($role) }
        }
        if ($skipped.Count -gt 0) {
            Add-ErrorLog 'theme' ('missing or invalid colors in ' + $path + ': ' + ($skipped -join ', ') + ' (built-in Mocha colors used)')
        }

        # barColors 는 없어도 된다(그때는 바도 colors 의 색을 쓴다).
        $fileBarColors = Get-Field $parsed 'barColors'
        if ($null -ne $fileBarColors) {
            $ignored = New-Object System.Collections.Generic.List[string]
            foreach ($property in $fileBarColors.PSObject.Properties) {
                $hex = ([string]$property.Value).Trim()
                if ($script:BarColorRoles -contains $property.Name -and $hex -match '^#[0-9A-Fa-f]{6}$') {
                    $barColors[$property.Name] = $hex
                } else {
                    $ignored.Add($property.Name)
                }
            }
            if ($ignored.Count -gt 0) {
                Add-ErrorLog 'theme' ('invalid barColors in ' + $path + ': ' + ($ignored -join ', ') + ' (ignored)')
            }
        }
    } catch {
        Add-ErrorLog 'theme' ('cannot read ' + $path + ': ' + [string]$_.Exception.Message + ' (built-in Mocha colors used)')
    }

    # 바의 채운 부분 색: barColors 에 있으면 그 색, 없으면 같은 역할의 색.
    # (테마 파일을 못 읽은 경우에도 이 단계는 거쳐서, bar.* 색이 항상 있게 한다.)
    foreach ($role in $script:BarColorRoles) {
        $hex = $colors[$role]
        if ($barColors.ContainsKey($role)) { $hex = $barColors[$role] }
        $colors['bar.' + $role] = $hex
    }

    # 하이라이트 tint / tint-text 의 배경색: 역할 색을 바탕색(base)에 HighlightTintPercent(%) 만큼 섞은 연한 색.
    # 'tint.<역할>' 이라는 이름으로 넣는다(예: tint.folder). 하이라이트가 꺼져 있어도 계산해 둔다(네 번뿐이다).
    foreach ($role in @($script:HighlightRoles.Values)) {
        $colors['tint.' + $role] = Get-MixedColor $colors[$role] $colors['base'] $script:HighlightTintPercent
    }
    return $colors
}

function ConvertTo-ColorSequences {
    # "역할 -> hex" 표를 "역할 -> 그 색을 켜는 ESC 시퀀스" 표로 바꾼다.
    #   truecolor : ESC[38;2;R;G;Bm   (24비트 글자색)
    #   ansi16    : ESC[<코드>m        (터미널의 16색. 코드는 $script:Ansi16Codes)
    # -Background 를 주면 글자색 대신 배경색을 켜는 시퀀스를 만든다(smooth 바의 트랙, 하이라이트용).
    #   truecolor : ESC[48;2;R;G;Bm
    #   ansi16    : ESC[<글자색 코드 + 10>m   (30~37 -> 40~47, 90~97 -> 100~107)
    param([hashtable]$HexColors, [string]$Depth, [switch]$Background)
    $truecolorPrefix = '[38;2;'    # 글자색
    $ansi16Offset = 0
    if ($Background) {
        $truecolorPrefix = '[48;2;'    # 배경색
        $ansi16Offset = 10
    }
    $table = @{}
    foreach ($role in $HexColors.Keys) {
        if ($Depth -eq 'ansi16') {
            # 바의 채운 부분 색(bar.<역할>)은 16색에서는 따로 정할 수 없으므로 같은 역할의 코드를 쓴다.
            $codeRole = $role
            if ($codeRole.StartsWith('bar.', [System.StringComparison]::Ordinal)) { $codeRole = $codeRole.Substring(4) }
            if ($script:Ansi16Codes.ContainsKey($codeRole)) {
                $table[$role] = $script:Esc + '[' + [string]([int]$script:Ansi16Codes[$codeRole] + $ansi16Offset) + 'm'
            }
            continue
        }
        $hex = [string]$HexColors[$role]     # '#rrggbb' (Get-ThemeColors 가 형식을 확인했다)
        $red   = [Convert]::ToInt32($hex.Substring(1, 2), 16)
        $green = [Convert]::ToInt32($hex.Substring(3, 2), 16)
        $blue  = [Convert]::ToInt32($hex.Substring(5, 2), 16)
        $table[$role] = $script:Esc + $truecolorPrefix + [string]$red + ';' + [string]$green + ';' + [string]$blue + 'm'
    }
    return $table
}

# ============================================================================
# 4. 값 읽기 (stdin JSON / git / 계정 파일)
# ============================================================================

function Get-CurrentDir {
    # 현재 작업 폴더. workspace.current_dir 을 쓰고, 없으면 같은 값인 cwd 를 쓴다.
    param($Data)
    $dir = [string](Get-JsonValue $Data 'workspace.current_dir')
    if ([string]::IsNullOrEmpty($dir)) { $dir = [string](Get-JsonValue $Data 'cwd') }
    return $dir
}

function Get-ModelName {
    # 모델 표시 이름. display_name 이 없으면 id 를 쓴다.
    param($Data)
    $name = [string](Get-JsonValue $Data 'model.display_name')
    if ([string]::IsNullOrEmpty($name)) { $name = [string](Get-JsonValue $Data 'model.id') }
    return $name.Trim()
}

function Test-BeforeFirstResponse {
    # 이번 세션에서 아직 API 응답을 한 번도 받지 않았으면 $true.
    # rate_limits 는 첫 응답 뒤에야 오기 때문에, 값이 없을 때
    # "아직 안 온 것(loading..)"인지 "이 계정에는 없는 것(숨김)"인지 가르는 데 쓴다.
    # 응답을 받았다는 흔적이 하나라도 있으면 $false 다.
    param($Data)
    if ($null -ne (Get-JsonValue $Data 'rate_limits')) { return $false }
    if ($null -ne (Get-JsonValue $Data 'prompt_cache')) { return $false }
    if ($null -ne (Get-JsonValue $Data 'context_window.current_usage')) { return $false }
    $tokens = ConvertTo-Number (Get-JsonValue $Data 'context_window.total_input_tokens')
    if ($null -ne $tokens -and $tokens -gt 0) { return $false }
    $apiMs = ConvertTo-Number (Get-JsonValue $Data 'cost.total_api_duration_ms')
    if ($null -ne $apiMs -and $apiMs -gt 0) { return $false }
    return $true
}

function Invoke-GitCommand {
    # git 을 $Dir 에서 실행하고 @{ ExitCode; Output } 을 돌려준다. 시간이 초과되면 $null.
    # git 이 없거나 $Dir 이 없으면 예외가 난다(부르는 쪽에서 잡는다).
    #
    # '& git ... 2>$null' 을 쓰지 않는 이유: Windows PowerShell 5.1 은 리다이렉트한 stderr 를
    # 오류 레코드로 바꾸기 때문에 $ErrorActionPreference = 'Stop' 에서 예외가 되어 버린다.
    # Process 를 직접 쓰면 5.1 / 7 에서 동작이 같고 시간 제한도 걸 수 있다.
    param([string]$Dir, [string]$Arguments)
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = 'git'
    $startInfo.Arguments = $Arguments
    $startInfo.WorkingDirectory = $Dir        # 'git -C <경로>' 대신 작업 폴더로 지정(경로 인용 문제 없음)
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = $script:Utf8NoBom
    $startInfo.StandardErrorEncoding = $script:Utf8NoBom

    $process = [System.Diagnostics.Process]::Start($startInfo)
    try {
        # 두 스트림을 비동기로 읽어 두어야 버퍼가 차서 서로 기다리는 일이 없다.
        $outputTask = $process.StandardOutput.ReadToEndAsync()
        $null = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($script:GitTimeoutMs)) {
            try { $process.Kill() } catch { }
            return $null
        }
        return @{ ExitCode = $process.ExitCode; Output = ([string]$outputTask.Result).Trim() }
    } finally {
        $process.Dispose()
    }
}

function Read-GitBranch {
    # 현재 브랜치 이름을 git 으로 읽는다.
    # 반환: 브랜치 이름
    #       ''    : 보여줄 브랜치가 없음 (저장소가 아니거나, git 이 시간 안에 끝나지 않음)
    #       $null : git 을 실행하지 못함 (설치되지 않았거나 폴더가 없음)
    # '' 도 캐시에 들어간다. git 이 계속 느린 환경에서 상태줄이 갱신될 때마다 기다리지 않고,
    # 5초에 한 번만 다시 시도하게 하려는 것이다.
    param([string]$Dir)
    try {
        $result = Invoke-GitCommand $Dir 'rev-parse --abbrev-ref HEAD'
        if ($null -eq $result) { return '' }
        if ($result.ExitCode -eq 0 -and $result.Output.Length -gt 0) { return $result.Output }

        # rev-parse 는 첫 커밋 전인 저장소에서도 실패한다. 그때는 HEAD 가 가리키는 브랜치 이름을 읽는다.
        $result = Invoke-GitCommand $Dir 'symbolic-ref --short -q HEAD'
        if ($null -eq $result) { return '' }
        if ($result.ExitCode -eq 0 -and $result.Output.Length -gt 0) { return $result.Output }
        return ''
    } catch {
        # git 이 설치되지 않았거나 폴더가 없는 경우. 오류가 아니라 "브랜치 없음"으로 본다.
        return $null
    }
}

function Get-GitBranch {
    # 브랜치 이름. session_id 기준 임시 파일에 5초 동안 캐시해서 git 실행 횟수를 줄인다.
    # 캐시 파일: <임시 폴더>/jin-claude-statusline-git-<session_id>.txt
    #   1행 = 조회한 폴더, 2행 = 브랜치 이름(저장소가 아니면 빈 줄)
    param([string]$Dir, [string]$SessionId)

    $cacheFile = $null
    if (-not [string]::IsNullOrEmpty($SessionId)) {
        # session_id 를 파일 이름에 넣기 전에 안전한 글자만 남긴다.
        $safeId = [regex]::Replace($SessionId, '[^A-Za-z0-9_-]', '_')
        if ($safeId.Length -gt 64) { $safeId = $safeId.Substring(0, 64) }
        $cacheFile = Join-Path ([System.IO.Path]::GetTempPath()) ($script:AppName + '-git-' + $safeId + '.txt')
        try {
            if ([System.IO.File]::Exists($cacheFile)) {
                $age = ([DateTime]::UtcNow - [System.IO.File]::GetLastWriteTimeUtc($cacheFile)).TotalSeconds
                if ($age -ge 0 -and $age -lt $script:GitCacheSeconds) {
                    $cached = [System.IO.File]::ReadAllLines($cacheFile, $script:Utf8NoBom)
                    # 세션 도중 폴더를 옮기면 1행이 달라지므로 그때는 캐시를 쓰지 않는다.
                    if ($cached.Length -ge 2 -and $cached[0] -eq $Dir) { return $cached[1] }
                }
            }
        } catch {
            # 캐시를 못 읽으면 그냥 git 을 실행한다.
        }
    }

    $branch = Read-GitBranch $Dir
    if ($null -ne $branch -and $null -ne $cacheFile) {
        try {
            [System.IO.File]::WriteAllLines($cacheFile, [string[]]@($Dir, $branch), $script:Utf8NoBom)
        } catch {
            # 캐시를 못 써도 표시에는 영향이 없다.
        }
    }
    return $branch
}

function Read-AccountFile {
    # ~/.claude.json 의 원문을 돌려준다. 파일이 없으면 빈 문자열.
    # 계정 이메일과 (예전 버전 Claude Code 의) theme 값이 이 파일에 들어 있다.
    param([string]$HomeDir)
    $path = Join-Path $HomeDir '.claude.json'
    if (-not [System.IO.File]::Exists($path)) { return '' }
    return [System.IO.File]::ReadAllText($path, $script:Utf8NoBom)
}

function Get-AccountEmail {
    # 로그인한 계정의 이메일. stdin 에는 없어서 ~/.claude.json 의 oauthAccount.emailAddress 를 읽는다.
    #
    # 이 파일만 ConvertFrom-Json 을 쓰지 않고 정규식으로 읽는 이유:
    #   - projects 아래에 대소문자만 다른 키('c:/...' 와 'C:/...')가 함께 들어 있는 경우가 있는데,
    #     ConvertFrom-Json 은 그런 JSON 을 "중복 키" 오류로 거부한다(5.1 / 7 공통).
    #   - 파일이 수백 KB 라서 전체를 파싱하면 상태줄이 눈에 띄게 느려진다.
    param([string]$HomeDir)
    $text = Read-AccountFile $HomeDir
    if ($text.Length -eq 0) { return '' }
    # "oauthAccount": { ... } 안에서(중괄호가 다시 나오기 전까지) emailAddress 를 찾는다.
    return (Find-JsonString $text 'emailAddress' '"oauthAccount"\s*:\s*\{[^{}]*?')
}

# ============================================================================
# 5. segment 함수 (항목마다 하나)
# ============================================================================
# 규칙
#   - 인자는 $Ctx 하나: @{ Data = <stdin JSON>; Settings; Mode; ShowBars; Bar; Highlight; HomeDir; Now }
#   - 하이라이트(배경색)는 segment 함수가 아니라 Get-SegmentText 가 입힌다(Format-Highlighted).
#   - 표시할 것이 있으면 조각(New-Part)을 차례로 출력하고, 없으면 아무것도 출력하지 않는다(= 항목 숨김).
#   - 여기서 예외가 나면 Get-SegmentText 가 잡아서 그 항목만 건너뛴다.
#   - 조각은 공백 한 칸으로 이어 붙는다. 색은 조각의 역할(-Role)로 정하고 Format-Parts 가 입힌다.

function New-Part {
    # 항목을 이루는 조각 하나.
    #   -Role   : 색을 정하는 역할 이름(folder, branch, muted ...). 비우면 색을 입히지 않는다(터미널 기본색).
    #   -Bold   : 굵게 (폴더 / 브랜치 / 계정 이메일은 모든 모드에서 항상 굵게)
    #   -Icon   : 아이콘 조각. 개인 설정 icons 가 "none" 이면 빠지고, -Alt 가 있으면 그 글자로 대신한다.
    #   -Joined : 앞 조각에 공백 없이 붙인다(block 바에서 채운 칸 바로 뒤에 오는 빈 칸).
    #   -BackRole : 배경색을 정하는 역할 이름. 비우면 배경색을 입히지 않는다(smooth 바의 트랙에만 쓴다).
    param([string]$Text, [string]$Role = '', [switch]$Bold, [switch]$Icon, [string]$Alt = '', [switch]$Joined, [string]$BackRole = '')
    # 값에 제어 문자(ESC, 줄바꿈 등)가 섞여 있으면 상태줄이 깨지므로 지운다.
    # (색과 굵게의 ESC 는 여기가 아니라 Format-Parts 가 붙인다.)
    $clean = [regex]::Replace($Text, '[\u0000-\u001F\u007F-\u009F]', '')
    return [pscustomobject]@{
        Text   = $clean
        Role   = $Role
        Bold   = [bool]$Bold
        Icon   = [bool]$Icon
        Alt    = $Alt
        Joined = [bool]$Joined
        Back   = $BackRole
    }
}

function Get-BarParts {
    # 사용률 바를 이루는 조각을 낸다. 이 모드가 바를 그리지 않으면(Compact) 아무것도 내지 않는다.
    #
    # 채운 부분의 색은 'bar.<역할>'(테마의 barColors, 없으면 역할 색과 같다)이고, % 글자는 호출한 쪽이 역할 색으로 그린다.
    #
    # smooth: 1/8칸 단위로 채운다. 조각 하나로 만든다. 양 끝은 각지다.
    #     글자색 = 채운 부분 색, 배경색 = barEmpty 색(트랙)
    #     [꽉 찬 블록 x N][부분 블록 1개][공백 ...]   <- 공백 자리에는 배경색(트랙)만 보인다.
    #     부분 블록은 U+258F(1/8칸) ~ U+2589(7/8칸). 왼쪽부터 채워지는 글자라서 같은 칸의 나머지는 트랙 색이 된다.
    #     10칸일 때 42% -> 4칸 + 2/8, 12% -> 1칸 + 2/8, 95% -> 9칸 + 4/8
    # round: smooth 바의 양 끝에 반원 마개를 한 칸씩 붙인다(조각 3개, 공백 없이 이어 붙임).
    #     마개는 배경색 없이 글자색만 쓴다. 바 몸통과 이어져 보이도록 색을 맞춘다.
    #       왼쪽 마개   : 조금이라도 찼으면 채운 부분 색, 0 이면 트랙 색
    #       오른쪽 마개 : 끝까지 찼으면 채운 부분 색, 아니면 트랙 색
    # block (기본): 칸 단위로 채운다. 채운 칸(채운 부분 색) + 빈 칸(barEmpty 색). 설정의 bar.filled / bar.empty 글자를 쓴다.
    #     기본 글자는 둘 다 아래쪽 3/4 블록(U+2586)이라, 색을 빼면 모양이 같고 색으로만 채운 양이 보인다.
    #     채운 칸 수는 반올림한다(0.5 는 올림). 10칸일 때 42% -> 4칸, 12% -> 1칸, 4% -> 0칸, 95% -> 10칸.
    param($Ctx, [double]$Percent, [string]$Role)
    if (-not $Ctx.ShowBars) { return }
    $width = [int]$Ctx.Bar.Width
    $ratio = [math]::Max(0.0, [math]::Min(100.0, $Percent)) / 100.0
    $fillRole = 'bar.' + $Role    # 채운 부분의 색 역할

    if ($Ctx.Bar.Style -ne 'block') {
        # smooth / round 공통: 바 전체를 1/8칸 단위로 센 다음(반올림) 꽉 찬 칸 수와 나머지(0~7)로 나눈다.
        $eighths = [int][math]::Floor(($ratio * $width * 8) + 0.5)
        $full = [int][math]::Floor($eighths / 8)
        $rest = $eighths % 8
        $text = [string]$script:Glyph.BarFilled * $full
        $used = $full
        if ($rest -gt 0) {
            # 나머지가 1 이면 U+258F(1/8), 7 이면 U+2589(7/8). 코드포인트가 1씩 줄어들수록 한 칸씩 더 찬다.
            $text += [char]::ConvertFromUtf32(0x2590 - $rest)
            $used++
        }
        # 남은 칸은 공백으로 채운다. 배경색이 깔려 있어서 트랙으로 보인다.
        $body = $text + (' ' * ($width - $used))

        if ($Ctx.Bar.Style -eq 'round') {
            $leftRole = 'barEmpty'
            if ($eighths -gt 0) { $leftRole = $fillRole }
            $rightRole = 'barEmpty'
            if ($eighths -ge ($width * 8)) { $rightRole = $fillRole }
            New-Part $script:Glyph.BarCapLeft -Role $leftRole
            New-Part $body -Role $fillRole -BackRole 'barEmpty' -Joined
            New-Part $script:Glyph.BarCapRight -Role $rightRole -Joined
            return
        }

        New-Part $body -Role $fillRole -BackRole 'barEmpty'
        return
    }

    $filled = [int][math]::Floor(($ratio * $width) + 0.5)
    if ($filled -gt 0) {
        New-Part ([string]$Ctx.Bar.Filled * $filled) -Role $fillRole
    }
    if ($filled -lt $width) {
        # 채운 칸이 있으면 그 뒤에 공백 없이 붙이고, 없으면(0칸) 빈 칸만으로 바를 만든다.
        New-Part ([string]$Ctx.Bar.Empty * ($width - $filled)) -Role 'barEmpty' -Joined:($filled -gt 0)
    }
}

function Get-ContextRole {
    # 컨텍스트 사용률에 따른 색 역할: 70% 미만 contextOk, 70% 이상 contextWarn, 90% 이상 contextDanger.
    param([double]$Percent)
    if ($Percent -ge $script:ContextDangerPercent) { return 'contextDanger' }
    if ($Percent -ge $script:ContextWarnPercent) { return 'contextWarn' }
    return 'contextOk'
}

function Get-PaceRole {
    # 사용량의 색 역할을 "페이스"로 정한다. 같은 30% 라도 창이 막 시작됐으면 빠른 것이고 끝나갈 때면 느린 것이다.
    #
    #   경과율 = 1 - (resets_at - 지금) / 창 길이        (0~1 로 자른다)
    #   차이   = 사용률(%) - 경과율(%)
    #     사용률이 90% 이상           -> paceDanger (페이스와 상관없이)
    #     차이가 -10%p 이하           -> paceOk     (시간 대비 덜 썼다)
    #     차이가 -10%p ~ +10%p        -> paceWarn   (시간과 비슷하게 쓰고 있다)
    #     차이가 +10%p 초과           -> paceDanger (시간보다 앞서 쓰고 있다)
    #   resets_at 이 없으면 경과율을 알 수 없으므로 paceOk 로 둔다(90% 이상일 때만 paceDanger).
    #
    # $ResetsAt 은 타입을 붙이지 않는다([double] 로 받으면 $null 이 0 으로 바뀌어 "값 없음"을 알 수 없다).
    param([double]$Percent, $ResetsAt, [double]$WindowSeconds, [DateTime]$Now)
    if ($Percent -ge $script:PaceDangerPercent) { return 'paceDanger' }
    if ($null -eq $ResetsAt -or $WindowSeconds -le 0) { return 'paceOk' }

    $epoch = [DateTime]::new(1970, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
    $nowSeconds = ($Now.ToUniversalTime() - $epoch).TotalSeconds
    $elapsed = 1.0 - (([double]$ResetsAt - $nowSeconds) / $WindowSeconds)
    $elapsed = [math]::Max(0.0, [math]::Min(1.0, $elapsed))

    $difference = $Percent - ($elapsed * 100.0)
    if ($difference -le (-1 * $script:PaceMarginPoints)) { return 'paceOk' }
    if ($difference -le $script:PaceMarginPoints) { return 'paceWarn' }
    return 'paceDanger'
}

function Get-SegmentFolder {
    # 폴더명: workspace.current_dir 의 마지막 폴더
    param($Ctx)
    $dir = Get-CurrentDir $Ctx.Data
    if ([string]::IsNullOrEmpty($dir)) { return }
    New-Part $script:Glyph.Folder -Icon
    New-Part (Get-LeafName $dir) -Role 'folder' -Bold
}

function Get-SegmentBranch {
    # git 브랜치. git 저장소가 아니면 숨긴다.
    param($Ctx)
    $dir = Get-CurrentDir $Ctx.Data
    if ([string]::IsNullOrEmpty($dir)) { return }
    $branch = Get-GitBranch $dir ([string](Get-JsonValue $Ctx.Data 'session_id'))
    if ([string]::IsNullOrEmpty($branch)) { return }
    New-Part $script:Glyph.Branch -Icon
    New-Part $branch -Role 'branch' -Bold
}

function Get-SegmentModel {
    # 모델명 (예: Opus 5.5). 짧게 표시하는 모드(Compact)에서는 첫 단어만(Opus).
    param($Ctx)
    $name = Get-ModelName $Ctx.Data
    if ([string]::IsNullOrEmpty($name)) { return }
    if ($Ctx.Short) { $name = @($name -split '\s+')[0] }
    New-Part $script:Glyph.Model -Icon
    New-Part $name -Role 'model'
}

function Get-SegmentEffort {
    # effort (low / medium / high / xhigh / max). 모델이 effort 를 지원하지 않으면 값이 없다.
    param($Ctx)
    $level = ([string](Get-JsonValue $Ctx.Data 'effort.level')).Trim()
    if ([string]::IsNullOrEmpty($level)) { return }
    New-Part $level -Role 'effort'
}

function Get-SegmentFast {
    # fast mode 가 켜져 있을 때만 번개를 표시한다. 아이콘을 끈 경우에는 'fast' 글자로 대신한다.
    # effort 바로 옆에 붙는 항목이라 색도 effort 와 같은 역할을 쓴다.
    param($Ctx)
    if ((Get-JsonValue $Ctx.Data 'fast_mode') -ne $true) { return }
    New-Part $script:Glyph.Fast -Role 'effort' -Icon -Alt 'fast'
}

function Get-SegmentEmail {
    # 계정 이메일. 값이 없으면 숨긴다. 흐린 보조 정보(muted)지만 굵게는 유지한다.
    param($Ctx)
    $email = (Get-AccountEmail $Ctx.HomeDir).Trim()
    if ([string]::IsNullOrEmpty($email)) { return }
    New-Part $script:Glyph.Email -Icon
    New-Part $email -Role 'muted' -Bold
}

function Get-SegmentContext {
    # 컨텍스트 사용률: 'Context <바> 42%'. 바와 % 는 사용률에 따라 색이 바뀐다(Get-ContextRole).
    # 항상 표시하는 항목이라, 첫 응답 전처럼 값이 null 이면 0% 로 보여준다.
    # 짧게 표시하는 모드(Compact)에서는 'Context' 라벨 없이 아이콘과 % 만 낸다: '🧠 42%'.
    #   아이콘을 끈 경우에는 숫자만 남지 않도록 아이콘 자리에 'Context' 를 대신 쓴다.
    # 토큰 수(84k/200k)와 경고(⚠ /compact)는 따로 있는 항목이다(tokens, ctxhint).
    param($Ctx)
    $percent = ConvertTo-Number (Get-JsonValue $Ctx.Data 'context_window.used_percentage')
    if ($null -eq $percent) { $percent = 0 }
    $role = Get-ContextRole $percent
    if ($Ctx.Short) {
        New-Part $script:Glyph.Context -Icon -Alt 'Context'
    } else {
        New-Part $script:Glyph.Context -Icon
        New-Part 'Context'
    }
    Get-BarParts $Ctx $percent $role
    New-Part (Format-Percent $percent) -Role $role
}

function Get-UsageParts {
    # 5시간 / 7일 사용량의 공통 부분.
    #   값이 있으면            -> '5h <바> 12%'  (바와 % 는 페이스 색. Get-PaceRole)
    #   없고 첫 응답 전이면    -> '5h loading..'
    #   없고 응답을 받은 뒤면  -> 숨김 (구독 계정이 아니거나, 그 창의 리셋 시각이 지난 경우)
    # 리셋 시각은 따로 있는 항목이다(reset5h, reset7d).
    param($Ctx, [string]$WindowKey, [string]$Label, [string]$IconGlyph)
    $percent = ConvertTo-Number (Get-JsonValue $Ctx.Data ('rate_limits.' + $WindowKey + '.used_percentage'))
    if ($null -ne $percent) {
        $resetsAt = ConvertTo-Number (Get-JsonValue $Ctx.Data ('rate_limits.' + $WindowKey + '.resets_at'))
        $role = Get-PaceRole $percent $resetsAt $script:WindowSeconds[$WindowKey] $Ctx.Now
        New-Part $IconGlyph -Icon
        New-Part $Label
        Get-BarParts $Ctx $percent $role
        New-Part (Format-Percent $percent) -Role $role
        return
    }
    if (Test-BeforeFirstResponse $Ctx.Data) {
        New-Part $IconGlyph -Icon
        New-Part $Label
        New-Part 'loading..' -Role 'muted'
    }
}

function Get-SegmentUsage5h {
    # 5시간 사용량
    param($Ctx)
    Get-UsageParts $Ctx 'five_hour' '5h' $script:Glyph.Usage5h
}

function Get-SegmentUsage7d {
    # 7일 사용량
    param($Ctx)
    Get-UsageParts $Ctx 'seven_day' '7d' $script:Glyph.Usage7d
}

function Get-SegmentCache {
    # 프롬프트 캐시 적중률: prompt_cache.hit_ratio (0~1). 첫 응답 전에는 값이 없어 숨긴다.
    param($Ctx)
    $ratio = ConvertTo-Number (Get-JsonValue $Ctx.Data 'prompt_cache.hit_ratio')
    if ($null -eq $ratio) { return }
    New-Part $script:Glyph.Cache -Icon
    New-Part 'cache'
    New-Part (Format-Percent ($ratio * 100))
}

function Get-SegmentDuration {
    # 세션 시간: cost.total_duration_ms 를 '1h 12m' 또는 '25m' 로 표시한다.
    param($Ctx)
    $ms = ConvertTo-Number (Get-JsonValue $Ctx.Data 'cost.total_duration_ms')
    if ($null -eq $ms -or $ms -lt 0) { return }
    $totalMinutes = [math]::Floor($ms / 60000)
    $hours = [math]::Floor($totalMinutes / 60)
    $minutes = $totalMinutes - ($hours * 60)
    if ($hours -gt 0) {
        $text = ('{0}h {1}m' -f [long]$hours, [long]$minutes)
    } else {
        $text = ('{0}m' -f [long]$minutes)
    }
    New-Part $script:Glyph.Duration -Icon
    New-Part $text
}

function Get-SegmentDate {
    # 날짜와 요일: '12/02 Wed'.
    # ToString('MM/dd') 는 '/' 가 로캘의 날짜 구분자로 바뀌고 요일도 한글로 나올 수 있다.
    # 그래서 숫자를 직접 조합하고 요일은 고정 목록에서 고른다.
    param($Ctx)
    $now = $Ctx.Now
    $text = ('{0:00}/{1:00} {2}' -f $now.Month, $now.Day, $script:DayNames[[int]$now.DayOfWeek])
    New-Part $script:Glyph.Date -Icon
    New-Part $text
}

function Get-SegmentSession {
    # 세션 이름: session_name. 값이 없으면 숨긴다.
    # Claude Code 는 /rename 으로 붙인 이름이 없으면 AI 가 만든 세션 제목을 이 값으로 넘긴다.
    # stdin 만으로는 둘을 구분할 수 없어서 값이 있으면 그대로 보여준다.
    param($Ctx)
    $name = ([string](Get-JsonValue $Ctx.Data 'session_name')).Trim()
    if ([string]::IsNullOrEmpty($name)) { return }
    New-Part $script:Glyph.Session -Icon
    New-Part $name
}

function Format-TokenCount {
    # 토큰 수를 짧게: 999 이하는 그대로, 1000 이상은 k(1000 단위 내림), 100만 이상은 M(소수 한 자리까지 내림).
    #   84000 -> 84k, 200000 -> 200k, 279059 -> 279k, 1000000 -> 1M, 1500000 -> 1.5M
    # 소수 연산과 로캘 서식을 쓰지 않고 정수로만 만든다(소수점이 ',' 로 바뀌지 않게).
    param([double]$Count)
    if ($Count -ge 1000000) {
        $tenths = [long][math]::Floor($Count / 100000)        # 0.1M 단위
        $whole = [long][math]::Floor($tenths / 10)
        $fraction = $tenths % 10
        if ($fraction -eq 0) { return ([string]$whole + 'M') }
        return ([string]$whole + '.' + [string]$fraction + 'M')
    }
    if ($Count -ge 1000) { return ([string]([long][math]::Floor($Count / 1000)) + 'k') }
    return [string]([long][math]::Floor($Count))
}

function Get-SegmentTokens {
    # 컨텍스트 토큰 수: '84k/200k' (지금 컨텍스트에 든 토큰 / 컨텍스트 창 크기).
    # total_input_tokens 는 이번 요청의 입력 토큰 합계(= 지금 컨텍스트 크기)이고, used_percentage 와 같은 기준이다.
    # 둘 중 하나라도 없으면 숨긴다. 색은 넣지 않는다(역할 없는 보조 글자).
    param($Ctx)
    $used = ConvertTo-Number (Get-JsonValue $Ctx.Data 'context_window.total_input_tokens')
    $size = ConvertTo-Number (Get-JsonValue $Ctx.Data 'context_window.context_window_size')
    if ($null -eq $used -or $null -eq $size -or $used -lt 0 -or $size -le 0) { return }
    New-Part ((Format-TokenCount $used) + '/' + (Format-TokenCount $size))
}

function Get-SegmentCtxHint {
    # 컨텍스트 경고: 사용률이 thresholds.ctxHint(기본 80%) 이상이면 '⚠ /compact'.
    # 색은 90% 미만 contextWarn(peach), 90% 이상 contextDanger(red). 기준 아래면 숨긴다.
    # Compact 는 줄 정의에 이 항목이 없어서 % 글자 색만 바뀐다.
    param($Ctx)
    $percent = ConvertTo-Number (Get-JsonValue $Ctx.Data 'context_window.used_percentage')
    if ($null -eq $percent -or $percent -lt $Ctx.CtxHint) { return }
    $role = 'contextWarn'
    if ($percent -ge $script:ContextDangerPercent) { $role = 'contextDanger' }
    New-Part ($script:Glyph.Warning + ' /compact') -Role $role
}

function Get-ResetParts {
    # 사용량 창의 리셋 시각: '↻ 14:30' (5시간) / '↻ Fri 09:00' (7일, -WithDay). PC 의 현지 시각이다.
    # 그 창의 사용률과 리셋 시각이 둘 다 있을 때만 보인다(사용량이 안 보이는데 리셋 시각만 남지 않게).
    # 요일은 날짜 항목처럼 고정 목록(영어 3글자)에서 고른다. 색은 흐린 보조 정보(muted).
    param($Ctx, [string]$WindowKey, [switch]$WithDay)
    $percent = ConvertTo-Number (Get-JsonValue $Ctx.Data ('rate_limits.' + $WindowKey + '.used_percentage'))
    $resetsAt = ConvertTo-Number (Get-JsonValue $Ctx.Data ('rate_limits.' + $WindowKey + '.resets_at'))
    if ($null -eq $percent -or $null -eq $resetsAt) { return }
    $epoch = [DateTime]::new(1970, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
    $local = $epoch.AddSeconds($resetsAt).ToLocalTime()
    $text = ('{0:00}:{1:00}' -f $local.Hour, $local.Minute)
    if ($WithDay) { $text = $script:DayNames[[int]$local.DayOfWeek] + ' ' + $text }
    New-Part ($script:Glyph.Reset + ' ' + $text) -Role 'muted'
}

function Get-SegmentReset5h {
    # 5시간 사용량의 리셋 시각 (usage5h 바로 뒤에 둔다)
    param($Ctx)
    Get-ResetParts $Ctx 'five_hour'
}

function Get-SegmentReset7d {
    # 7일 사용량의 리셋 요일과 시각 (usage7d 바로 뒤에 둔다)
    param($Ctx)
    Get-ResetParts $Ctx 'seven_day' -WithDay
}

# ============================================================================
# 6. 줄 조립
# ============================================================================

function Format-Colored {
    # 글자를 역할의 색으로 감싼다: <색 켜기> 글자 <ESC[39m>.
    # 역할이 비었거나 색 표에 없으면(테마를 읽기 전, 오류 대체 출력) 글자를 그대로 돌려준다.
    param([string]$Text, [string]$Role)
    if ($Role.Length -gt 0 -and $script:Colors.ContainsKey($Role)) {
        return ([string]$script:Colors[$Role] + $Text + $script:ColorOff)
    }
    return $Text
}

function Format-Parts {
    # 조각들을 한 항목의 문자열로 만든다. 표시할 것이 없으면 빈 문자열.
    # 조각 하나의 모양: <색 켜기><굵게 켜기> 글자 <굵게 끄기><색 끄기>
    #   - 굵게를 색 안쪽에 두고 ESC[22m 으로 끄므로, 굵게가 끝나도 색은 그대로 남는다.
    #   - 색은 조각마다 ESC[39m 으로 닫으므로 다음 조각이나 다음 줄로 번지지 않는다.
    param([object[]]$Parts)
    $builder = [System.Text.StringBuilder]::new()
    foreach ($part in $Parts) {
        if ($null -eq $part) { continue }
        $text = [string]$part.Text
        # 아이콘을 끈 경우: 아이콘 조각은 대체 글자로 바꾸고, 대체 글자가 없으면 뺀다.
        if ($part.Icon -and -not $script:UseIcons) { $text = [string]$part.Alt }
        if ($text.Length -eq 0) { continue }
        if ($part.Bold) { $text = $script:BoldOn + $text + $script:BoldOff }
        $text = Format-Colored $text ([string]$part.Role)
        # 배경색(smooth 바의 트랙)은 가장 바깥에서 켜고 ESC[49m 으로 끈다: <배경 켜기><색 켜기> 글자 <색 끄기><배경 끄기>
        # 배경색 표가 비어 있으면(테마 처리 실패) 배경 없이 나온다.
        $back = [string]$part.Back
        if ($back.Length -gt 0 -and $script:BackColors.ContainsKey($back)) {
            $text = [string]$script:BackColors[$back] + $text + $script:BackOff
        }
        # 조각 사이는 공백 한 칸. -Joined 조각(block 바의 빈 칸)은 앞 조각에 바로 붙인다.
        if ($builder.Length -gt 0 -and -not $part.Joined) { [void]$builder.Append(' ') }
        [void]$builder.Append($text)
    }
    return $builder.ToString()
}

function Format-Highlighted {
    # 하이라이트(배경색)를 입힌 항목 문자열. 폴더 / 브랜치 / 모델 / 계정 항목에만 쓴다.
    #   $Role      : 하이라이트 색을 정하는 역할($script:HighlightRoles 의 값. 예: folder, muted)
    #   $Highlight : Resolve-HighlightSettings 의 결과(Style 은 none 이 아니다)
    #
    # 색 (배경 / 글자)
    #   solid     : 역할 색        / base(바탕색)
    #   tint      : tint.<역할>    / 역할 색
    #   tint-text : tint.<역할>    / text(일반 글자색)
    #   글자색은 조각 중 역할이 있는 것(항목의 글자)에만 입힌다. 아이콘 조각은 원래대로 색이 없다.
    #
    # 모양 (<배경> = 배경색 켜기, <마개색> = 배경과 같은 색을 글자색으로 켜기)
    #   square : <배경>(공백)아이콘 글자(공백)ESC[49m          <- 배경 안쪽 양옆에 공백 한 칸
    #   그 밖  : <마개색>왼쪽 마개 ESC[39m <배경>아이콘 글자 ESC[49m <마개색>오른쪽 마개 ESC[39m
    #   배경은 항목 전체를 한 번 켜고 한 번 끈다. 안쪽 조각들은 글자색(ESC[39m)과 굵게(ESC[22m)만 끄므로 배경이 끊기지 않는다.
    #
    # 배경색이 색 표에 없으면(테마 처리 실패) 하이라이트 없이 원래 모양으로 그린다.
    param([object[]]$Parts, [string]$Role, $Highlight)
    $backRole = $Role
    $textRole = 'base'
    if ($Highlight.Style -eq 'tint') {
        $backRole = 'tint.' + $Role
        $textRole = $Role
    } elseif ($Highlight.Style -eq 'tint-text') {
        $backRole = 'tint.' + $Role
        $textRole = 'text'
    }
    if (-not ($script:BackColors.ContainsKey($backRole) -and $script:Colors.ContainsKey($backRole))) {
        return (Format-Parts $Parts)
    }

    # 항목의 글자 조각만 하이라이트용 글자색으로 바꾼다(조각은 이 항목을 그릴 때마다 새로 만든 것이라 바꿔도 된다).
    foreach ($part in $Parts) {
        if ($null -ne $part -and ([string]$part.Role).Length -gt 0) { $part.Role = $textRole }
    }
    $inner = Format-Parts $Parts
    if ($inner.Length -eq 0) { return '' }

    $back = [string]$script:BackColors[$backRole]
    if ($Highlight.Shape -eq 'square') {
        return ($back + ' ' + $inner + ' ' + $script:BackOff)
    }
    $caps = $script:HighlightCaps[$Highlight.Shape]
    $capColor = [string]$script:Colors[$backRole]
    return ($capColor + $caps[0] + $script:ColorOff + $back + $inner + $script:BackOff + $capColor + $caps[1] + $script:ColorOff)
}

function Get-SegmentText {
    # 항목 하나를 문자열로 만든다. 항목마다 try/catch 로 감싸서,
    # 한 항목이 실패해도 로그만 남기고 나머지 항목은 그대로 그린다.
    param($Ctx, [string]$Name)
    if (-not $script:SegmentFunctions.ContainsKey($Name)) {
        Add-ErrorLog 'layout' ('unknown segment "' + $Name + '"')
        return ''
    }
    try {
        $parts = @(& $script:SegmentFunctions[$Name] $Ctx)
        # 하이라이트를 켰고 하이라이트 대상 항목(폴더 / 브랜치 / 모델 / 계정)이면 배경색을 입혀 그린다.
        if ($Ctx.Highlight.Style -ne 'none' -and $script:HighlightRoles.ContainsKey($Name)) {
            return (Format-Highlighted $parts $script:HighlightRoles[$Name] $Ctx.Highlight)
        }
        return (Format-Parts $parts)
    } catch {
        Add-ErrorLog ('segment:' + $Name) $_
        return ''
    }
}

function Build-Line {
    # 줄 정의(항목 이름과 '|' 의 목록)를 한 줄의 문자열로 만든다.
    #   - '|' 사이의 항목들은 한 묶음이 되어 공백으로 이어진다.
    #   - 묶음과 묶음 사이에는 구분자(세로선)가 들어간다.
    #   - 값이 없어 통째로 빈 묶음은 구분자와 함께 사라진다.
    # $Tokens 는 소문자로 다듬은 이름 목록이다(Build-StatusText 가 만든다).
    # $Cache 는 "항목 이름 -> 그린 문자열" 표다. 좁은 터미널에서 줄을 여러 번 다시 만들 때
    # 같은 항목을 다시 그리지 않으려고 쓴다(계정 파일 읽기, 오류 로그가 한 번만 일어나게).
    param($Ctx, [object[]]$Tokens, [hashtable]$Cache)
    $groups = New-Object System.Collections.Generic.List[string]
    $current = New-Object System.Collections.Generic.List[string]
    foreach ($name in $Tokens) {
        if ($name -eq '|') {
            if ($current.Count -gt 0) {
                $groups.Add(($current -join ' '))
                $current.Clear()
            }
            continue
        }
        if (-not $Cache.ContainsKey($name)) { $Cache[$name] = Get-SegmentText $Ctx $name }
        $text = [string]$Cache[$name]
        if (-not [string]::IsNullOrEmpty($text)) { $current.Add($text) }
    }
    if ($current.Count -gt 0) { $groups.Add(($current -join ' ')) }
    # 구분자는 separator 역할의 색으로 그린다(색 표가 비어 있으면 색 없이).
    $separator = ' ' + (Format-Colored $script:Glyph.Separator 'separator') + ' '
    return ($groups -join $separator)
}

function Build-StatusText {
    # 모든 줄을 만들어 줄바꿈으로 잇는다. 빈 줄은 출력하지 않는다.
    #   1. 줄 정의를 소문자 이름 목록으로 바꾸면서 hide 로 숨긴 항목($Ctx.Hidden)을 뺀다.
    #   2. 폭 제한($WidthLimit, Get-WidthLimit)이 있으면, 넘치는 줄이 없어질 때까지
    #      $DropOrder 의 단계를 앞에서부터 하나씩 적용하고 줄을 다시 만든다.
    #        항목 이름 : 지금 넘치는 줄에서만 그 항목을 뺀다(넘치지 않는 줄은 그대로 둔다).
    #        shortbars : 모든 줄의 바를 5칸으로 줄인다(줄마다 바 길이가 달라 보이지 않게).
    #      단계를 다 써도 넘치면 그대로 낸다(Claude Code 가 끝을 '…' 로 자른다).
    param($Ctx, [object[]]$Lines, $DropOrder = @(), $WidthLimit = $null)

    # 1) 줄마다 이름 목록(List)을 만든다. 항목을 빼는 단계에서 이 목록을 줄인다.
    $lineTokens = New-Object System.Collections.Generic.List[object]
    foreach ($line in $Lines) {
        $tokens = New-Object System.Collections.Generic.List[string]
        foreach ($token in @($line)) {
            $name = ([string]$token).Trim().ToLowerInvariant()
            if ($name -eq '|' -or -not $Ctx.Hidden.ContainsKey($name)) { $tokens.Add($name) }
        }
        $lineTokens.Add($tokens)
    }
    $cache = @{}
    $texts = @(foreach ($tokens in $lineTokens) { Build-Line $Ctx $tokens.ToArray() $cache })

    # 2) 좁은 터미널: 넘치는 줄이 있으면 dropOrder 순서로 줄인다.
    if ($null -ne $WidthLimit) {
        foreach ($step in $DropOrder) {
            $over = @(for ($i = 0; $i -lt $texts.Count; $i++) {
                if ((Measure-DisplayWidth $texts[$i]) -gt $WidthLimit) { $i }
            })
            if ($over.Count -eq 0) { break }

            $changed = $false
            if ($step -eq $script:ShortBarsStep) {
                if ($Ctx.Bar.Width -gt $script:ShortBarWidth) {
                    $Ctx.Bar.Width = $script:ShortBarWidth
                    # 바가 있는 항목은 새 칸 수로 다시 그려야 하므로 캐시에서 지운다.
                    foreach ($name in $script:BarSegments) { [void]$cache.Remove($name) }
                    $changed = $true
                }
            } else {
                foreach ($i in $over) {
                    # 같은 이름이 한 줄에 여러 번 있어도 모두 뺀다.
                    while ($lineTokens[$i].Remove($step)) { $changed = $true }
                }
            }
            if ($changed) {
                $texts = @(foreach ($tokens in $lineTokens) { Build-Line $Ctx $tokens.ToArray() $cache })
            }
        }
    }

    $output = New-Object System.Collections.Generic.List[string]
    foreach ($text in $texts) {
        if (-not [string]::IsNullOrEmpty($text)) { $output.Add($text) }
    }
    return ($output -join "`n")
}

# ============================================================================
# 7. 오류 대체 출력 / 로그 저장 / 출력
# ============================================================================

function Get-FallbackText {
    # 전체가 실패했을 때의 한 줄. 색과 굵게 없이 '<폴더 아이콘> 폴더 | <모델 아이콘> 모델' 만 만든다.
    # (조각에 역할과 굵게를 주지 않고, 구분자도 색 없는 $script:SeparatorText 를 쓴다.)
    # 폴더와 모델을 둘 다 못 읽으면 고정 문구(jin-claude-statusline: error)를 돌려준다.
    $folder = ''
    $model = ''
    try {
        if ($null -ne $script:InputData) {
            # JSON 은 읽혔는데 그 뒤 단계에서 실패한 경우: 파싱된 값을 쓴다.
            $dir = Get-CurrentDir $script:InputData
            if (-not [string]::IsNullOrEmpty($dir)) { $folder = Get-LeafName $dir }
            $model = Get-ModelName $script:InputData
        } elseif (-not [string]::IsNullOrEmpty($script:InputText)) {
            # JSON 파싱 자체가 실패한 경우: 원문에서 정규식으로 두 값만 찾아본다.
            $dir = Find-JsonString $script:InputText 'current_dir'
            if ([string]::IsNullOrEmpty($dir)) { $dir = Find-JsonString $script:InputText 'cwd' }
            if (-not [string]::IsNullOrEmpty($dir)) { $folder = Get-LeafName $dir }
            $model = (Find-JsonString $script:InputText 'display_name').Trim()
        }
    } catch {
        # 여기서도 실패하면 아래에서 고정 문구로 넘어간다.
    }

    $pieces = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrEmpty($folder)) {
        $pieces.Add((Format-Parts @((New-Part $script:Glyph.Folder -Icon), (New-Part $folder))))
    }
    if (-not [string]::IsNullOrEmpty($model)) {
        $pieces.Add((Format-Parts @((New-Part $script:Glyph.Model -Icon), (New-Part $model))))
    }
    if ($pieces.Count -eq 0) { return $script:LastResortText }
    return ($pieces -join $script:SeparatorText)
}

function Save-ErrorLog {
    # 모아 둔 오류를 <데이터 폴더>/error.log 뒤에 붙이고 최근 100줄만 남긴다.
    # 오류가 한 건도 없으면 파일을 건드리지 않는다.
    param([string]$DataDir)
    if ($script:ErrorLines.Count -eq 0) { return }
    try {
        if (-not [System.IO.Directory]::Exists($DataDir)) { [void][System.IO.Directory]::CreateDirectory($DataDir) }
        $path = Join-Path $DataDir 'error.log'
        $all = New-Object System.Collections.Generic.List[string]
        if ([System.IO.File]::Exists($path)) { $all.AddRange([System.IO.File]::ReadAllLines($path, $script:Utf8NoBom)) }
        $all.AddRange($script:ErrorLines)
        $skip = [math]::Max(0, $all.Count - $script:ErrorLogMaxLines)
        $keep = $all.GetRange($skip, $all.Count - $skip).ToArray()
        [System.IO.File]::WriteAllLines($path, $keep, $script:Utf8NoBom)
    } catch {
        # 로그를 못 써도 상태줄은 계속 나와야 한다.
    }
}

function Write-StatusText {
    # 상태줄 텍스트를 stdout 에 UTF-8 바이트로 직접 쓴다.
    # [Console]::OutputEncoding 도 UTF-8 로 맞추지만(터미널에서 직접 실행했을 때 글자가 맞게 보이도록),
    # 콘솔이 없는 환경에서는 그 설정이 실패할 수 있어서 바이트를 직접 쓰는 방법을 함께 쓴다.
    # 이 함수는 Initialize-State 가 실패한 뒤에도 불리므로 $script: 변수에 기대지 않는다.
    param([string]$Text)
    $encoding = New-Object System.Text.UTF8Encoding($false)
    try { [Console]::OutputEncoding = $encoding } catch { }
    $bytes = $encoding.GetBytes($Text + "`n")
    $stream = [Console]::OpenStandardOutput()
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Flush()
}

# ============================================================================
# 8. main
# ============================================================================

function Invoke-StatusLine {
    # 정상 경로를 실행하고 상태줄 텍스트를 돌려준다.
    # 어느 단계에서든 예외가 나면 로그에 남기고 오류 대체 출력을 돌려준다.
    $dataDir = ''
    try {
        try {
            $homeDir = Get-HomeDir
            $dataDir = Join-Path (Join-Path $homeDir '.claude') $script:AppName   # error.log / last-input.json 위치

            # 1) 입력: stdin -> (덤프) -> JSON
            $script:InputBytes = Read-StdinBytes
            Save-InputDump $script:InputBytes $dataDir
            $script:InputText = ConvertTo-InputText $script:InputBytes
            $script:InputData = ConvertFrom-InputJson $script:InputText

            # 2) 설정
            $settings = Get-Settings $homeDir
            $icons = ([string](Get-Field $settings 'icons')).Trim().ToLowerInvariant()
            if ($icons -eq 'none') {
                $script:UseIcons = $false
            } elseif ($icons -ne 'emoji') {
                Add-ErrorLog 'config' ('unknown icons "' + $icons + '", using "emoji"')
            }
            $layout = Resolve-Layout $settings

            # 3) 색: flavor 와 색 깊이를 정해서 "역할 -> ESC 시퀀스" 표를 만든다.
            #    테마 파일이 없거나 깨진 경우는 Get-ThemeColors 가 내장 Mocha 로 대신한다.
            #    그 밖의 예상하지 못한 오류가 나도 상태줄은 나와야 하므로 따로 감싼다(그때는 색 없이 그린다).
            #    색 깊이는 하이라이트 설정에도 쓰므로, 아래에서 실패해도 값이 있도록 먼저 기본값을 넣어 둔다.
            $colorDepth = 'truecolor'
            try {
                $themeName = Resolve-ThemeName $settings $homeDir
                $themeColors = Get-ThemeColors $themeName
                $colorDepth = Resolve-ColorDepth $settings
                $script:Colors = ConvertTo-ColorSequences $themeColors $colorDepth                   # 글자색
                $script:BackColors = ConvertTo-ColorSequences $themeColors $colorDepth -Background   # 배경색(smooth 바의 트랙, 하이라이트)
            } catch {
                Add-ErrorLog 'theme' $_
                $script:Colors = @{}
                $script:BackColors = @{}
            }

            # 4) 조립
            $ctx = @{
                Data     = $script:InputData
                Settings = $settings
                Mode     = $layout.Mode
                ShowBars = $layout.ShowBars              # 이 모드에서 바를 그릴지
                Bar      = Resolve-BarSettings $settings # 바의 칸 수와 글리프
                Highlight = Resolve-HighlightSettings $settings $colorDepth   # 폴더 / 브랜치 / 모델 / 계정의 배경색
                Short    = $layout.Short                 # 짧게 표시(Compact): 모델 첫 단어, 컨텍스트 라벨 없음
                Hidden   = Resolve-HiddenItems $settings # hide 로 뺀 항목 이름 -> $true
                CtxHint  = Resolve-CtxHint $settings     # 이 % 부터 컨텍스트 경고
                HomeDir  = $homeDir
                Now      = Get-Now
            }
            # 좁은 터미널이면(COLUMNS - 4 보다 넓은 줄이 있으면) dropOrder 순서로 항목을 빼면서 조립한다.
            $text = Build-StatusText $ctx $layout.Lines (Resolve-DropOrder $settings) (Get-WidthLimit)
            if ([string]::IsNullOrEmpty($text)) { throw 'nothing to show' }
            return $text
        } catch {
            Add-ErrorLog 'main' $_
            return (Get-FallbackText)
        }
    } finally {
        if (-not [string]::IsNullOrEmpty($dataDir)) { Save-ErrorLog $dataDir }
    }
}

# 여기서부터 실제 실행. 무슨 일이 있어도 한 줄을 출력하고 exit 0 으로 끝낸다.
$statusText = $null
try {
    Initialize-State
    $statusText = Invoke-StatusLine
} catch {
    $statusText = $null
}
if ([string]::IsNullOrEmpty($statusText)) { $statusText = 'jin-claude-statusline: error' }
try { Write-StatusText $statusText } catch { }
exit 0
