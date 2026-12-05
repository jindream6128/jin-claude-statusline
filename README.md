# jin-claude-statusline

Claude Code 터미널용 상태줄입니다. [Catppuccin](https://github.com/catppuccin/catppuccin) 팔레트 기반의 색, 3가지 모드(Compact / Default / Full),
컨텍스트·사용량 바를 보여 줍니다. Windows(내장 PowerShell 5.1)와 macOS(PowerShell 7)에서 같은 스크립트로 동작합니다.

> **Claude Code 에게 이 저장소 URL 을 주고 설치를 부탁받았다면:** 아래 세 명령을 사용자에게 안내하세요.
> 앞의 두 줄은 플러그인 설치, 마지막 줄은 설정 마법사입니다(모드 / 숨길 항목 / 테마를 묻고 `~/.claude/settings.json` 의 `statusLine` 을 설정).
>
> ```
> /plugin marketplace add jindream6128/jin-claude-statusline
> /plugin install jin-claude-statusline@jin-claude-statusline
> /jin-claude-statusline:setup
> ```

## 미리보기

```text
[Compact]
📁 my-project 🌿 main 🤖 Opus │ 🧠 42% │ ⏳ 5h 12% │ 📆 7d 10%

[Default]
📁 my-project │ 🌿 main │ 🤖 Opus 5.5 high │ 👤 user@example.com
🧠 Context ▆▆▆▆▆▆▆▆▆▆ 42% │ ⏳ 5h ▆▆▆▆▆▆▆▆▆▆ 12% │ 📆 7d ▆▆▆▆▆▆▆▆▆▆ 10%

[Full]
📁 my-project │ 🌿 main │ 🤖 Opus 5.5 high ⚡ │ 👤 user@example.com
🧠 Context ▆▆▆▆▆▆▆▆▆▆ 42% 84k/200k │ 💾 cache 91% │ 🕒 1h 12m │ 💬 my-session
⏳ 5h ▆▆▆▆▆▆▆▆▆▆ 12% ↻ 14:30 │ 📆 7d ▆▆▆▆▆▆▆▆▆▆ 10% ↻ Fri 09:00 │ 📅 12/02 Wed
```

실제 화면에서는 바의 채운 칸과 빈 칸이 색으로 구분됩니다.

- **컨텍스트**: 70% 부터 주황, 90% 부터 빨강. 80% 이상이면 `⚠ /compact` 가 붙습니다(Compact 는 색만 바뀜).
- **5시간 / 7일 사용량**: 사용률을 "지난 시간"과 비교한 페이스로 색을 정합니다.
  시간보다 덜 썼으면 초록, 비슷하면 노랑, 앞서거나 90% 이상이면 빨강입니다.
  사용량은 claude.ai 구독 계정에서만 오고, 첫 응답 전에는 `loading..` 으로 보입니다.
- **좁은 터미널**: 줄이 터미널보다 넓으면 덜 중요한 항목(세션 이름, 세션 시간, 날짜, 캐시, 이메일 …)부터 하나씩 뺍니다.

## 필요한 것

- Claude Code **터미널**(CLI). 데스크톱 앱은 상태줄을 표시하지 않습니다.
- Windows: 추가 설치 없음(내장 Windows PowerShell 5.1 을 씁니다).
- macOS / Linux: PowerShell 7 (`pwsh`). macOS 는 `brew install --cask powershell`.
- git 브랜치를 보려면 git.

## 설치

### 플러그인으로 설치 (권장)

Claude Code 에서 차례로 입력합니다.

```
/plugin marketplace add jindream6128/jin-claude-statusline
/plugin install jin-claude-statusline@jin-claude-statusline
/jin-claude-statusline:setup
```

`setup` 이 모드 → 숨길 항목 → 테마를 묻고 설치를 끝냅니다. 하는 일은 다음과 같습니다.

1. 개인 설정 `~/.claude/jin-claude-statusline.json` 을 씁니다.
2. 렌더러를 고정 경로 `~/.claude/jin-claude-statusline/` 에 복사합니다(플러그인 폴더는 버전마다 바뀌기 때문).
3. 복사한 렌더러를 샘플 데이터로 한 번 실행해 봅니다. 실패하면 여기서 멈추고 `settings.json` 은 건드리지 않습니다.
4. `~/.claude/settings.json` 을 `settings.json.bak-<시각>` 으로 백업한 뒤 **`statusLine` 항목만** 바꿉니다.
   원래 쓰던 상태줄은 따로 저장해 두었다가 제거할 때 되돌립니다.

재시작은 필요 없습니다. 다음 갱신 때 새 상태줄이 나옵니다.

### 플러그인 없이 설치

저장소를 받아서 설치 스크립트를 직접 실행해도 됩니다. 인자 없이 실행하면 터미널에서 같은 질문을 합니다.

```powershell
git clone https://github.com/jindream6128/jin-claude-statusline.git
cd jin-claude-statusline

# Windows
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install.ps1
# macOS / Linux
pwsh -NoProfile -File scripts/install.ps1

# 질문 없이 한 번에
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install.ps1 -Mode default -Hide "email,cache" -Theme auto
```

## 사용법

### 명령

| 명령 | 하는 일 |
| --- | --- |
| `/jin-claude-statusline:setup` | 처음 설치, 또는 모드·숨길 항목·테마를 다시 고르기 |
| `/jin-claude-statusline:mode full` | 모드만 바꾸기 (`compact` / `default` / `full`) |
| `/jin-claude-statusline:theme latte` | 테마만 바꾸기 (`auto` / `latte` / `frappe` / `macchiato` / `mocha`) |
| `/jin-claude-statusline:update` | 플러그인을 업데이트한 뒤 새 버전 적용 (설정은 그대로, 질문 없음) |
| `/jin-claude-statusline:uninstall` | 상태줄 제거 (원래 쓰던 상태줄로 되돌림) |

모드와 테마는 바로 다음 갱신 때 반영됩니다.

### 프로젝트마다 다른 모드

프로젝트의 `.claude/settings.json` 에 환경변수를 넣으면 그 프로젝트에서만 모드가 바뀝니다.
이 값이 개인 설정의 `mode` 보다 우선합니다.

```json
{ "env": { "CLAUDE_SL_MODE": "full" } }
```

### 테마

- `auto`(기본): Claude Code 의 테마가 light 계열이면 Latte, 그 밖에는 Mocha.
- `latte`(밝은 배경), `frappe`, `macchiato`, `mocha`(어두운 배경).

### 개인 설정 파일

`~/.claude/jin-claude-statusline.json` 을 직접 고쳐도 됩니다. 적은 키만 기본값(`config.default.json`)을 덮어씁니다.
**최상위 키 단위로 통째로 바뀌므로**, 예를 들어 `bar` 를 적으면 `bar` 안에서 적지 않은 값은 기본값이 됩니다.

```json
{
  "mode": "default",
  "theme": "auto",
  "hide": ["email", "cache"],
  "icons": "emoji",
  "colorDepth": "truecolor",
  "bar": { "style": "block", "height": "3/4", "width": 10 },
  "thresholds": { "ctxHint": 80 }
}
```

| 키 | 값 (굵게 = 기본) | 설명 |
| --- | --- | --- |
| `mode` | compact / **default** / full | 표시 모드 |
| `theme` | **auto** / latte / frappe / macchiato / mocha | 색 테마 |
| `hide` | 항목 이름 목록 (**[]**) | 모든 모드에서 뺄 항목. 아래 "항목 이름" 참고 |
| `icons` | **emoji** / none | 이모지가 깨지는 터미널(예: 예전 콘솔 창, IntelliJ 내장 터미널)에서는 `none` |
| `colorDepth` | **truecolor** / ansi16 | 색이 이상하게 나오는 터미널에서는 `ansi16`(16색) |
| `bar.style` | **block** / smooth / round | 바 모양. smooth 는 1/8칸 단위, round 는 양 끝이 둥근 바(Powerline 글꼴 필요) |
| `bar.height` | full / **3/4** / 5/8 / 1/2 / line | block 바의 높이 |
| `bar.width` | 1~40 (**10**) | 바의 칸 수 |
| `highlight.style` | **none** / solid / tint / tint-text | 폴더·브랜치·모델·이메일 뒤의 배경색 |
| `highlight.shape` | square / **round** / slanted / pointed / round-plain | 배경의 양 끝 모양(round·slanted·pointed 는 Powerline 글꼴 필요) |
| `thresholds.ctxHint` | 1~100 (**80**) | 컨텍스트가 이 % 이상이면 `⚠ /compact` |
| `dropOrder` | 항목 이름 목록 | 좁은 터미널에서 빼는 순서. `shortBars` 는 "바를 5칸으로 줄이기" 단계 |

잘못된 값은 무시하고 기본값을 쓰며, 이유를 `~/.claude/jin-claude-statusline/error.log` 에 남깁니다.

### 항목 이름

`hide` 와 `dropOrder` 에 쓰는 이름입니다. 폴더·모델·컨텍스트는 숨길 수 없습니다.

| 이름 | 항목 | 이름 | 항목 |
| --- | --- | --- | --- |
| `branch` | git 브랜치 | `usage5h` | 5시간 사용량 |
| `effort` | effort (high 등) | `reset5h` | 5시간 리셋 시각 (Full) |
| `fast` | fast mode ⚡ | `usage7d` | 7일 사용량 |
| `email` | 계정 이메일 | `reset7d` | 7일 리셋 요일·시각 (Full) |
| `tokens` | 토큰 수 84k/200k (Full) | `cache` | 프롬프트 캐시 적중률 (Full) |
| `ctxhint` | 컨텍스트 경고 ⚠ /compact | `duration` | 세션 시간 (Full) |
| `date` | 날짜·요일 (Full) | `session` | 세션 이름 (Full) |

`usage5h` 를 숨기면 `reset5h` 도, `usage7d` 를 숨기면 `reset7d` 도 함께 숨습니다.

## 업데이트

상태줄은 고정 경로 `~/.claude/jin-claude-statusline/` 에 복사해 둔 렌더러를 실행합니다.
그래서 **플러그인만 업데이트해서는 상태줄이 바뀌지 않고**, 아래 세 단계를 차례로 해야 합니다.

1. 플러그인 업데이트: `/plugin` 메뉴에서 업데이트하거나, 터미널에서
   ```
   claude plugin marketplace update jin-claude-statusline
   claude plugin update jin-claude-statusline@jin-claude-statusline
   ```
2. Claude Code 에서 `/reload-plugins` (또는 재시작). 이래야 새 버전의 파일을 씁니다.
3. `/jin-claude-statusline:update`

`update` 는 아무것도 묻지 않고, 모드·숨길 항목·테마를 그대로 둔 채 렌더러만 새 버전으로 바꿉니다.

- 새 렌더러를 임시 폴더에서 먼저 시험 실행합니다. 실패하면 지금 쓰는 상태줄과 `settings.json` 은 그대로 둡니다.
- `settings.json` 은 `statusLine` 항목이 바뀌어야 할 때만 백업하고 고칩니다.
- `Version: 0.1.0 -> 0.2.0` 처럼 바뀐 버전을 보여 줍니다. `Already up to date` 가 나오면 1·2 단계가 아직 반영되지 않은 것입니다.
- 설치되어 있지 않으면 아무것도 바꾸지 않고 `setup` 을 안내합니다.

`setup` 을 다시 실행해도 새 버전이 설치되지만, 그때는 모드·숨길 항목·테마를 다시 고르게 됩니다.

플러그인 없이 설치했다면 저장소를 `git pull` 한 뒤 다음을 실행합니다.

```powershell
# Windows
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install.ps1 -Update
# macOS / Linux
pwsh -NoProfile -File scripts/install.ps1 -Update
```

## 제거

```
/jin-claude-statusline:uninstall
/plugin uninstall jin-claude-statusline@jin-claude-statusline
```

`uninstall` 은 `settings.json` 을 백업한 뒤 원래 쓰던 상태줄로 되돌리고(없었으면 `statusLine` 삭제),
개인 설정 파일과 `~/.claude/jin-claude-statusline/` 을 지웁니다. 백업 파일은 남깁니다.

## 문제 해결

- **상태줄이 안 보임**: 터미널에서 실행한 Claude Code 인지 확인하세요(데스크톱 앱은 표시하지 않습니다).
  `~/.claude/settings.json` 의 `statusLine.command` 가 `~/.claude/jin-claude-statusline/statusline.ps1` 을 가리키는지도 확인합니다.
- **오류 기록**: `~/.claude/jin-claude-statusline/error.log` (최근 100줄). 상태줄은 오류가 나도 최소한 폴더와 모델은 표시합니다.
- **이모지 자리가 네모로 나오거나 줄이 밀림**: 개인 설정에 `"icons": "none"`.
- **색이 이상함**: 개인 설정에 `"colorDepth": "ansi16"`.
- **입력 확인용 덤프**: 환경변수 `CLAUDE_SL_DUMP=1` 이면 마지막 입력 JSON 을 `~/.claude/jin-claude-statusline/last-input.json` 에 저장합니다.

## 개발

```powershell
# 샘플 입력으로 전체 검사 (렌더러, 설치 스크립트, 플러그인 파일)
powershell -NoProfile -ExecutionPolicy Bypass -File tests/run-samples.ps1

# 가짜 홈 폴더에서 설치 -> 설정 변경 -> 제거를 직접 해 보는 시뮬레이션 (실제 ~/.claude 는 건드리지 않음)
powershell -NoProfile -ExecutionPolicy Bypass -File tests/simulate-install.ps1
```

| 경로 | 내용 |
| --- | --- |
| `statusline.ps1` | 렌더러 (Claude Code 가 상태줄을 그릴 때마다 실행) |
| `config.default.json` | 기본 설정 (모드별 줄 배치, dropOrder 등) |
| `palettes/` | 테마별 색 (Catppuccin) |
| `scripts/install.ps1` | 설치 / 설정 변경(`-ConfigOnly`) / 업데이트(`-Update`) / 제거(`-Uninstall`) |
| `skills/` | 플러그인 명령 (setup / mode / theme / update / uninstall) |
| `.claude-plugin/` | 플러그인·마켓플레이스 매니페스트 |
| `samples/`, `tests/` | 검사용 입력과 검사 스크립트 |

## 라이선스

[MIT](LICENSE). 색 값은 Catppuccin 팔레트(MIT)에서 가져왔습니다 — [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
