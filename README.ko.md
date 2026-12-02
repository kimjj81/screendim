# screendim

[English](README.md) | **한국어**

단축키 하나로 연결된 모든 모니터 밝기를 0으로 내립니다. 아무 키나 누르거나, 클릭하거나, 화면 잠금을 해제(Touch ID 또는 암호)하면 이전 밝기로 돌아옵니다.

디스플레이의 영상 출력을 케이블을 뽑은 것처럼 완전히 끄고, 계속 꺼진 상태로 유지할 수도 있습니다.

앱 창도, Dock 아이콘도, 메뉴 막대 항목도 없습니다. CLI 하나와 사용자별 LaunchAgent만 있습니다.

- 내장 디스플레이와 macOS가 기본 지원하는 디스플레이(MacBook, Apple 디스플레이, 일부 Dell 모니터 등)는 DisplayServices로 조절합니다.
- 그 밖의 외장 모니터는 소프트웨어(감마)로 화면을 검게 만들고, DDC/CI를 지원하면 IOAVService로 밝기도 함께 낮춥니다. m1ddc 같은 별도 도구가 필요 없습니다.
- 전역 단축키는 Carbon `RegisterEventHotKey`를 씁니다. Karabiner도, 손쉬운 사용 권한도 필요 없습니다.

Apple Silicon Mac과 Xcode Command Line Tools(소스 빌드용)가 필요합니다.

## 설치

### Homebrew (권장)

```bash
brew tap kimjj81/screendim https://github.com/kimjj81/screendim
brew trust --formula kimjj81/screendim/screendim   # Homebrew 최신 버전은 외부 tap 신뢰 등록이 필요
brew install screendim
screendim install
```

`screendim install`은 로그인 항목을 등록하고 단축키 감시를 바로 시작합니다. 로그인 항목은 `$(brew --prefix)/opt/screendim/bin/screendim`을 가리키므로 `brew upgrade` 후에도 다시 설치할 필요가 없습니다.

업데이트:

```bash
brew update && brew upgrade screendim
```

실행 중인 에이전트는 다음 로그인 때까지 이전 바이너리를 씁니다. 바로 새 버전을 쓰려면 `screendim install`을 다시 실행하세요.

### 소스에서 빌드

```bash
git clone https://github.com/kimjj81/screendim.git
cd screendim
make
./screendim install      # 바이너리를 ~/.local/bin에 복사하고 로그인 항목을 등록
```

`screendim`을 이름만으로 실행하려면 `~/.local/bin`이 `PATH`에 있어야 합니다.

### 소스 설치에서 Homebrew로 바꾸기

Homebrew로 설치한 뒤 Homebrew 바이너리로 `screendim install`을 실행하세요. 예전 `~/.local/bin/screendim` 복사본을 지우고 로그인 항목이 Homebrew 경로를 가리키도록 바꿉니다.

```bash
$(brew --prefix)/bin/screendim install
hash -r                  # 셸이 기억하는 예전 경로를 지움
```

## 사용법

```
screendim                          도움말과 설치 상태
screendim install [--hotkey KEYS]  로그인 시 실행 등록 + 단축키 감시 (기본 ctrl+opt+cmd+b)
screendim uninstall                로그인 항목 제거 (~/.local/bin 복사본이 있으면 함께 제거)
screendim dim                      지금 어둡게; 키·클릭·잠금 해제가 있을 때까지 대기
screendim restore                  저장된 밝기로 복원
screendim status                   디스플레이별 현재 밝기
screendim display                  디스플레이 목록: ID, 이름, 연결 방식, 상태
screendim display off ID [--keep]  디스플레이 출력 끄기
screendim display on ID|all        다시 켜기
```

`KEYS`는 수정 키(`ctrl`, `opt`, `cmd`, `shift`)와 키 하나를 `+`로 이은 것입니다. 키는 영문자, 숫자, `f1`–`f19`, `space`, `escape` 등을 쓸 수 있습니다. 예: `cmd+shift+f12`, `ctrl+opt+d`. 단축키를 바꾸려면 `screendim install --hotkey ...`를 다시 실행하세요.

## 디스플레이 출력 끄기

연결된 디스플레이의 영상 출력을 케이블을 뽑지 않고도 뽑은 것처럼 끕니다. 예를 들어 모니터 하나를 썬더볼트(USB 허브·충전용)와 HDMI(화면용)로 함께 연결해 미러링하는 경우, 썬더볼트 쪽 출력을 끄면 Mac의 출력 하나가 비고 HDMI 쪽이 일반 디스플레이가 됩니다.

```
$ screendim display
ID    NAME          CONNECTION          STATE
3     DELL U4025QW  DisplayPort/USB-C   on, main
1     Built-in      internal            on
2     16            DisplayPort/USB-C   on
5     DELL U4025QW  HDMI                mirroring 3

$ screendim display off 3
Turned off DELL U4025QW (DisplayPort/USB-C). Keep it off? [y/N] (reverting in 15s) y
Kept off. It stays off after wake, reconnect and login while the screendim agent runs.
```

- 해상도를 바꿀 때처럼 유지할지 묻고, 15초 안에 `y`를 입력하지 않으면 다시 켭니다. 화면이 안 보이게 되면 그냥 기다리면 됩니다. `--keep`을 붙이면 묻지 않습니다(스크립트용).
- 유지한 디스플레이는 `~/.screendim-disabled-displays.json`에 기억됩니다. 백그라운드 에이전트가 로그인할 때와 잠자기 해제·재연결 뒤에 다시 끄므로, `screendim install`을 한 번 실행해 두세요.
- 켜져 있는 마지막 디스플레이는 끄지 않습니다. 내장 디스플레이도 포함되므로, 덮개를 연 상태라면 다른 연결이 빠져 있어도 기억된 디스플레이를 끕니다.
- `screendim display on 3`(또는 `on all`)으로 다시 켜면 기억에서도 지웁니다. 미러링도 이전 상태로 돌아옵니다. `screendim uninstall`은 기억된 디스플레이를 모두 다시 켭니다.
- 디스플레이 ID는 재연결이나 재시동 뒤에 바뀔 수 있습니다. 기억은 UUID로 하므로 문제없지만, ID를 입력하기 전에 `screendim display`로 현재 ID를 확인하세요.
- 출력이 꺼진 디스플레이는 어둡게 하기 대상에서 빠집니다.
- 메인 디스플레이를 끄면 다른 디스플레이가 메인이 됩니다. 미러링하던 디스플레이가 같은 자리를 이어받으므로 창은 보통 그대로 있습니다.
- 썬더볼트 연결도 "DisplayPort/USB-C"로 표시됩니다. macOS가 둘을 구분해 주지 않습니다.

## 제거

```bash
screendim uninstall
brew uninstall screendim      # Homebrew로 설치한 경우
brew untap kimjj81/screendim
```

## 동작 방식

- 어둡게 할 때 현재 밝기를 `~/.screendim-state.json`에 저장하고 모든 디스플레이를 0으로 설정합니다.
- macOS 기본 밝기 조절이 안 되는 디스플레이는 소프트웨어(감마 테이블)로 바로 검게 만듭니다. 그래서 독이나 HDMI 어댑터가 DDC를 막아도 동작합니다. DDC에 응답하는 모니터는 백그라운드에서 백라이트도 0으로 낮춥니다. 복원하면 원래 색으로 돌아옵니다.
- 키를 누르거나 마우스를 클릭하면 복원됩니다. 마우스 이동이나 수정 키만 누르는 것은 해당하지 않습니다.
- 화면이 잠긴 동안에는 키 입력을 무시하고, 잠금을 해제(Touch ID 또는 암호)하면 복원됩니다.
- 3초마다 내장 디스플레이를 0으로 다시 고정하고(자동 밝기 대응) 감마 블랙아웃도 다시 적용합니다.
- Touch ID 센서에 손가락만 대는 동작은 macOS가 앱에 알려주지 않아 감지할 수 없습니다.
- 로그인 항목은 `~/Library/LaunchAgents/io.github.kimjj81.screendim.plist`에 있습니다. 처음에 "백그라운드 항목이 추가됨" 알림이 한 번 뜰 수 있고, 시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램에서 확인할 수 있습니다.
- 에이전트는 UI 요소 프로세스로 실행되어 Dock, 메뉴 막대, ⌘-Tab 어디에도 나타나지 않습니다.
- `display off`는 `CGSConfigureDisplayEnabled`로 현재 세션에만 적용합니다. macOS 디스플레이 설정에는 아무것도 저장하지 않으므로, screendim이 실행 중이 아니면 재시동할 때 모든 디스플레이가 다시 켜집니다. 에이전트는 디스플레이 변경을 감지하고, 변경이 끝나고 2초쯤 뒤에 기억된 디스플레이를 다시 끕니다.

## 문제 해결

**`brew install` 중 `Your Command Line Tools (CLT) does not support macOS …`**
Command Line Tools가 macOS보다 오래된 경우입니다. 시스템 설정 → 일반 → 소프트웨어 업데이트에서 갱신하세요. 업데이트가 보이지 않으면 다시 설치합니다.

```bash
sudo rm -rf /Library/Developer/CommandLineTools
sudo xcode-select --install
```

**`screendim executables are shadowed by commands in ~/.local/bin`**
소스 설치 복사본이 `PATH`에서 먼저 잡히는 경우입니다. [소스 설치에서 Homebrew로 바꾸기](#소스-설치에서-homebrew로-바꾸기)를 참고하세요.

**`could not register hotkey`**
다른 앱이 이미 그 단축키를 쓰고 있습니다. `screendim install --hotkey ...`로 다른 단축키를 지정하세요.

**어두워지지 않는 모니터가 있음**
`screendim status`를 실행해 보세요. `gamma`로 표시되면 DDC에 응답하지 않는 모니터입니다(독이나 HDMI 어댑터를 거칠 때 흔합니다). 화면은 검게 되지만 백라이트는 켜져 있습니다. 이런 모니터가 있으면 `status`는 6초쯤 걸리지만, 어둡게 할 때는 기다리지 않습니다. DDC를 지원하는 모니터라면 모니터 OSD 메뉴에서 DDC/CI가 켜져 있는지 확인하거나 USB-C/DisplayPort로 직접 연결해 보세요.

**화면이 어두운 채로 남음**
`screendim restore`를 실행하세요.

**`display off` 후 화면이 나오지 않음**
아무것도 입력하지 말고 15초 기다리면 다시 켜집니다. 이미 유지하기로 했다면 아직 보이는 다른 화면이나 SSH에서 `screendim display on all`을 실행하세요.

**꺼 둔 디스플레이가 다시 켜짐**
에이전트가 다시 꺼 주므로 실행 중인지 확인하세요. `screendim`을 실행하면 `agent running`으로 나와야 합니다. 아니면 `screendim install`을 실행하세요. 켜져 있는 디스플레이가 그것 하나뿐일 때도 끄지 않습니다.

## 참고

- 사용자 Mac에서 소스로 빌드하므로 코드 서명이나 노터라이즈가 필요 없습니다(링커가 임시 서명을 하고, 격리 표시가 붙지 않습니다).
- 비공개 프레임워크 DisplayServices와 IOAVService, 비공개 함수 `CGSConfigureDisplayEnabled`를 사용합니다. 향후 macOS 업데이트에서 바뀔 수 있습니다.

## 라이선스

MIT
