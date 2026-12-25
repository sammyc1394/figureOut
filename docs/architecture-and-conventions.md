# 폴더 구조 및 코드 컨벤션

`lib/src/` 하위 폴더의 역할과 기준, 그리고 코드 컨벤션을 정리한 문서입니다.
새 파일을 만들거나 코드를 리뷰할 때 기준으로 사용합니다.

> 관련 문서(작성 예정): 요건 정의(명령어) md, 상수 정리 md

> 포물선 이동 명령: [P 명령과 Stage 5 M6 구성](parabola-movement.md)

> 직선 이동과 가속: [Z 명령](z-movement.md)

## 1. 폴더 구조

```
lib/
├── main.dart              # 앱 진입점, 초기화, GoRouter 정의
└── src/
    ├── behaviors/         # 에디터 명령어 및 명령 동작
    ├── components/        # 게임 월드의 Flame 컴포넌트
    ├── config/            # 앱/게임의 정적 설정
    ├── effect/            # 게임 내 시각/연출 효과
    ├── functions/         # 상태 없는 공용 로직/유틸리티 (필요 시 생성)
    ├── game_modes/        # 게임 모드별 진입 클래스와 컨트롤러
    ├── routes/            # 화면(Screen/Overlay)과 라우트 인자
    ├── services/          # 외부 시스템/지속 상태와 상호작용하는 서비스
    └── temp/              # 추후 삭제 예정인 임시 구현
```

### 폴더별 역할과 기준

| 폴더 | 역할 | 넣는 기준 | 현재 예시 |
|---|---|---|---|
| `behaviors/` | 에디터 명령어 해석 및 도형에 적용되는 동작 | `ShapeBehavior`를 구현하는 명령어(B/M/Z/L/C/DDr 등), wait/disappear 같은 타이밍 명령 | `BCommand`, `MCommand`, `ZCommand`, `TimingCommand`, `shapeBehavior` |
| `components/` | 게임 화면에 실제로 올라가는 객체와 그 공통 mixin/인터페이스 | `PositionComponent` 계열 도형·HUD 컴포넌트, 도형이 공유하는 mixin | `CircleShape`, `HexagonShape`, `PauseButton`, `OrderableShape`, `UserRemovable` |
| `config/` | 정적 설정 | 상수, 번역 데이터, 테마/환경/게임 설정 | `config`, `translation_data`, `theme_mode_scope` |
| `effect/` | 시각/연출 효과 | 폭발, 소멸, 패널티, 조각 낙하 등 효과와 효과용 Painter | `AttackExplosionEffect`, `CircleDisappearEffect`, `PenaltyEffect` |
| `functions/` | 상태를 갖지 않는 공용 로직 | 입력 → 계산 → 결과 형태의 순수 함수 | `play_coordinates.dart`, `gesture_geometry.dart` |
| `game_modes/` | 게임 모드 | 모드별 `FlameGame` 클래스와 모드 컨트롤러 | `OneSecondGame`, `endless_game_controller` |
| `routes/` | 화면 이동과 화면 UI | 라우트로 열리는 화면, 오버레이 위젯, 라우트 인자 클래스 | `MainMenu`, `StageSelect`, `PausedScreen`, `route_args` |
| `services/` | 서비스 계층 | 저장소, API, SDK, 광고, 분석, 오디오 등 외부 시스템 또는 지속 상태와 상호작용 | `HeartService`, `AdManager`, `AudioManager`, `AnalyticsService`, `SheetService` |
| `temp/` | 임시 구현 | 삭제 예정인 임시 코드. 새 코드는 넣지 않는다 | `RefreshButton` |

### 새 파일을 어디에 둘지 판단하는 순서

1. 에디터 명령어나 도형 동작인가? → `behaviors/`
2. 게임 월드에 올라가는 Flame 컴포넌트인가? → `components/`
3. 그리는 효과(폭발, 소멸 등)인가? → `effect/`
4. 외부 시스템(저장소, 네트워크, SDK)이나 지속 상태를 다루는가? → `services/`
5. 상수·설정 값인가? → `config/`
6. 라우트로 열리는 화면인가? → `routes/`
7. 상태 없는 순수 계산인가? → `functions/`
8. 게임 모드 자체인가? → `game_modes/`

### 의존 방향

- `routes/`, `game_modes/`는 `components/`, `behaviors/`, `effect/`, `services/`, `config/`를 사용할 수 있다.
- `components/`는 `behaviors/`, `effect/`, `config/`, `services/`를 사용할 수 있다.
- `config/`, `services/`는 화면(`routes/`)이나 게임 컴포넌트(`components/`)에 의존하지 않는다.

## 2. 에셋 구조

```
assets/
├── .env                   # API 키 등 비밀 값 (git 추적 대상 아님, 코드에 값 직접 기재 금지)
├── audio/                 # BGM(bgm_*.mp3), 도형별 효과음(pop_*.mp3, pop_*.flac)
├── fonts/                 # 폰트 파일 (Gaegu, Moulpali)
├── shapes/                # 게임 도형 이미지 (Circle_3x.png, Hexagon_3x.png 등)
├── source/                # 앱 패키지에 포함하지 않는 원본 에셋
├── menu/
│   ├── common/            # 공통 UI 아이콘/카드 (하트, 설정, 결과 팝업, 시작 화면 등)
│   ├── mission/           # 미션 선택 화면 (격자선, 별, 미니게임 버튼)
│   └── stage/             # 일반·잠금 스테이지 이미지
└── (루트)                 # 위 폴더에 정리되지 않은 기존 UI 이미지와 텍스처
```

### 폴더별 기준

| 폴더 | 넣는 기준 | 예시 |
|---|---|---|
| `audio/` | 재생되는 모든 사운드. BGM은 `bgm_*`, 효과음은 도형/동작 이름 접두사 | `bgm_main_1.mp3`, `pop_circle.mp3`, `pop_hexagon_loop.mp3` |
| `fonts/` | 폰트 파일. `pubspec.yaml`의 `fonts:`에 family로 등록 | `Gaegu-Regular.ttf` |
| `shapes/` | 게임 월드에 그려지는 도형 이미지 | `Circle_3x.png`, `Pentagon_3x.png` |
| `menu/common/` | 여러 화면에서 함께 쓰는 UI 요소 | `Main_heart.svg`, `Result_exit.svg`, `Pause_button_blue.svg` |
| `menu/mission/` | 미션 선택 화면 전용 | `grid_vertical_left.svg`, `Star_gold_left.svg`, `mini_game_label.svg` |
| `menu/stage/` | 스테이지 선택 화면용 그래픽 | `stage_1.webp`, `stage_2_locked.webp` |
| `source/` | 보관용 원본. `pubspec.yaml`에 등록하지 않는다. | `noise_texture.png`, `tutorial_hand.png` |
| 루트 | 기존에 루트에 있던 UI 이미지, 텍스처. **새 에셋은 루트에 추가하지 않는다** | `Back_button_beige.png` |

스테이지와 미션 상단의 하트와 아이콘은 `menu/common/Main_*.svg`를 사용한다. 미션과 업적 화면의 `MissionStar`는 `Star_gold_*.svg`의 금색 윤곽선을 공유한다. 내부 경로의 `currentColor`만 금색 또는 투명으로 지정한다. 이전 상단 바 이미지와 별 윤곽선, 하트 충전 팝업 원본은 번들에서 제외한 `assets/source/retired_menu/`에 보관한다. 하트와 도형 숫자는 `Gaegu-Header.ttf`를 `GaeguHeader`로 등록해 사용한다.

PNG 10개는 Node.js 24.22.2의 zlib 1.3.2.1에서 압축 수준 7~9, 메모리 수준 8·9, 기본·필터·RLE 전략을 비교해 기존보다 작은 IDAT만 적용했다. 해제한 스캔라인, 해상도, RGBA 픽셀과 IDAT 외 청크가 동일하다. 별 SVG 통합과 이전 메뉴 리소스 제외를 합쳐 패키징 대상 원본이 296,402바이트 줄었다. APK와 스토어 다운로드 크기는 별도 측정이 필요하다.

### 에셋 규칙

- 새 에셋은 용도에 맞는 하위 폴더에 추가한다. 화면 전용이면 해당 화면 폴더, 여러 화면에서 쓰면 `menu/common/`.
- 벡터로 표현 가능한 UI는 SVG, 질감이 있거나 래스터 이미지가 필요한 경우는 PNG를 사용한다.
- 고해상도 이미지는 `_3x` 접미사를 붙인다 (예: `Circle_3x.png`).
- 상태가 있는 UI는 `이름_상태` 형식으로 만든다 (예: `Black_Default`, `Black_Selected`, `Exit_basic`, `Exit_pressed`).
- 파일 이름에 공백을 쓰지 않는다. (기존 `Type 1_default.svg`, `Replay_button beige.png` 같은 파일은 변경하지 않는다.)
- 새 폴더를 만들면 `pubspec.yaml`의 `flutter: assets:`에 폴더 경로를 반드시 추가한다.
  `assets/`만 등록하면 하위 폴더 파일은 포함되지 않는다.
- 코드에서 에셋 경로를 문자열로 직접 반복해서 쓰지 말고, 반복되는 경로는 상수로 모아서 사용한다.
- 에셋을 삭제하거나 이동할 때는 `lib/`에서 해당 경로를 참조하는 곳이 없는지 먼저 검색한다.

화면 배경은 단색으로 표시한다. 이전 배경 질감의 WebP와 PNG 원본은 `assets/source/`에 보관하며 Flutter 번들에서 제외한다. Pillow 12.1.1/libwebp 1.6.0에서 무손실, quality 65, method 3, exact 모드로 변환하고 sRGB 프로필을 포함했다. 디코딩한 1875×4060 RGBA 픽셀은 모두 일치하며, 파일 크기는 14,394,422바이트에서 9,236,194바이트로 줄었다.

스테이지 선택 화면에는 아티스트가 제공한 스테이지 1~7 일반·잠금 그래픽의 무손실 WebP 14개를 포함한다. 고해상도 PNG 원본은 `assets/source/stage/`, 이전 저해상도 PNG는 `assets/source/stage_legacy/`에 보관한다. 일반 스테이지 3~5에는 이전 배치를 유지하도록 투명 여백만 추가했다. WebP는 lossless, quality 75, method 3, exact 모드와 sRGB 프로필을 사용하며 변환 전후 RGBA가 일치한다. 고해상도 PNG 451,805바이트를 WebP 147,742바이트로 줄였다.

미션 시작 전 조작 안내에는 디자이너의 Tap·Trap·Slice·Hold·Stretch 원본을 무손실 WebP로 변환해 `menu/common/how_to_play_*.webp`로 포함한다. 원본 PNG는 `source/how_to_play/`에 보관한다. 변환본은 해상도와 디코딩한 RGBA 픽셀이 원본과 일치하고, 총 49,246바이트에서 20,982바이트로 줄었다. 이전 조작 안내에 사용한 손 이미지 `how_to_play_hand.png`와 변환본은 `assets/source/`에 보관한다. 기존 튜토리얼 애니메이션은 `menu/common/tutorial_hand.svg`를 사용하며, 해당 PNG 원본은 `source/tutorial_hand.png`에 보관한다.

## 3. 코드 컨벤션

현재 코드에서 공통으로 쓰이는 방식을 기준으로 정리했습니다. 린트는 `analysis_options.yaml`의 `flutter_lints`를 따릅니다.

### 파일/클래스 이름

- 클래스 이름은 `UpperCamelCase`, 변수·메서드는 `lowerCamelCase`, 상수는 `lowerCamelCase`(예: `maxHearts`).
- Dart 파일 이름은 `snake_case`를 사용한다 (예: `circle_shape.dart`, `heart_service.dart`).
  기존 PascalCase 파일은 2026-10-31 린트 정리 요청에 따라 import와 함께 변경했다.
- 한 파일에는 대표 클래스 하나를 두고, 파일 이름은 그 클래스 이름과 대응시킨다.
- private 위젯/보조 클래스는 같은 파일 안에서 `_` 접두사를 붙인다 (예: `_ResultPanel`).

### import

- `lib/` 안의 파일은 `package:figureout/src/...` 절대 경로 import를 기본으로 한다.
  같은 폴더 안의 가까운 파일끼리는 상대 경로를 쓰는 경우도 있다(`behaviors/` 내부 등).
- import는 Dart/Flutter/외부 패키지, 프로젝트 파일 순서로 묶는다.

### 게임·화면 모듈 경계

- `game_modes/one_second_game.dart`에 게임 상태와 Flame 콜백을 둔다. 같은 게임 인스턴스에 접근하는 미션 진행, 생성, 시간, 제스처, 일시정지, 결과, 튜토리얼 안내 구현은 라이브러리 내부의 `part`로 나눈다. 재정의하는 메서드는 게임 클래스에 유지한다.
- `game_modes/endless_game.dart`에서 무한 모드 게임을 실행한다. `routes/endless_game_screen.dart`에서 화면 생명주기를 관리하며, 결과 화면은 `endless_result_overlay.dart`, 순위표와 닉네임 편집은 각각 `leaderboard_dialog.dart`, `nickname_dialog.dart`에서 관리한다.
- `routes/tutorial_demos.dart`가 애니메이션 컨트롤러와 페이지 순서를 관리한다. `routes/tutorial/`의 각 시연은 같은 재생 시간과 그리기 도구를 사용한다.
- `SheetService`는 열 이름과 미션 구성을 읽고 `sheet_commands.dart`에 기존 랜덤 컨텍스트를 전달한다. 오디오 설정 UI는 `settings_sound_options.dart`, 배경음 전환과 효과음 재생은 각각 `bgm_transition.dart`, `effect_players.dart`에서 다룬다. 플레이어와 앱 생명주기는 기존 `AudioManager`가 관리한다.

### 서비스 작성

- 전역 단일 인스턴스가 필요한 서비스는 `Service.instance` 싱글톤으로 작성한다 (`LoggerService`, `AnalyticsService`).
- `AchievementService`는 앱 시작·복귀 시 기기 현지 날짜를 중복 없이 기록한다. 미션 시작 전 `HowToPlayOverlay`의 첫 프레임이 표시되거나 설정 튜토리얼의 마지막 시연을 마치면 동일한 튜토리얼 업적에 최초 완료일을 한 번만 저장한다. `/achievements`에서 방문일과 튜토리얼을 합친 7개 업적의 진행률과 수령 여부를 표시한다.
- `HeartService`는 충전·소모·보상 처리를 직렬화한다. 기존 잔액과 충전 시각을 이어받고, 이후 변경 시 잔액·다음 충전 시각·수령한 업적 ID를 하나의 JSON 값으로 저장한다. 자연 충전과 광고 보상은 최대 5개까지 채우며 업적 보상은 5개를 초과할 수 있다.
- `SharedPreferences` 키는 문자열 상수로 관리하고, 같은 키를 여러 곳에서 문자열 리터럴로 반복하지 않는다.

### 상수와 설정

- 게임/UI에서 공통으로 쓰는 값은 `config/config.dart`에 둔다 (게임 크기, 색, 폰트, 하트 개수 등).
- 번역 문자열은 `config/translation_data.dart`와 Google Sheet 번역을 통해 관리하며, 화면에 직접 문자열을 하드코딩하지 않는다.
- `main.dart`에서 시트 병합 후 `howto_trap`, `howto_hold`, `howto_tap_to_play`의 영어 문구만 로컬 값을 우선한다. 원본 이미지와 번역 키의 Trap·Hold 명칭은 유지한다.
- 비밀 값(API 키 등)은 코드에 넣지 않고 `assets/.env`에서 읽는다.

### 로그

- 디버그 로그는 `LoggerService`를 사용한다.
- Android와 iOS의 분석 이벤트는 `AnalyticsService.instance.logEvent(...)`로 Firebase Analytics에 보낸다. Firebase 초기화 직후 프로세스당 한 번 `app_launched`를 요청한다. 광고 요청 가능 여부를 분석 동의로 사용하지 않는다.
- `AnalyticsService`에서 이벤트마다 `build_type`을 추가한다. QA APK를 제외한 릴리스는 `production`, 나머지는 `qa`로 기록한다. `AdManager`는 보상형 광고 요청, 로드 성공, 실패, 보상 획득을 각각 기록한다.
- 무한 모드 개인 기록은 기기에 보관한다. 온라인 리더보드용 Firestore 생성과 보안 규칙 배포는 보류 중이다. 설치 UUID는 플레이어 인증 수단으로 사용하지 않는다.

### 주석

- 주석은 "왜 그렇게 했는지"가 필요한 곳에 쓴다. 코드만 봐도 알 수 있는 내용은 쓰지 않는다.
- 주석 언어는 한국어와 영어가 섞여 있다. 같은 파일 안에서는 하나의 언어로 통일한다.
- 사용하지 않는 코드는 주석으로 남기지 않고 삭제한다 (git 기록으로 복구 가능).

### 라우팅과 화면

- 라우트는 `main.dart`의 `GoRouter`에서 정의하고, 화면 간에 넘기는 값은 `routes/route_args.dart`의 인자 클래스를 사용한다.
- 새 화면은 `routes/`에 만들고 `main.dart`에 경로를 추가한다.

### 도형(Flame 컴포넌트) 작성

- 도형은 `components/`에 두고, 공통 동작은 mixin/추상 클래스(`OrderableShape`, `ResizableShape`, `UserRemovable`, `BlinkAlphaTarget`)로 분리한다.
- 도형에 적용되는 이동/크기 변경 같은 명령은 `behaviors/`에서 `ShapeBehavior`를 구현한다.
- 도형이 사라질 때의 연출은 `effect/`에 두고, 도형 클래스 안에 직접 그리기 코드를 늘리지 않는다.
- 일반 도형의 체력은 중앙에 표시한다. 순서 도형의 `ShapeOrderBadge`는 크기가 바뀌면 도형별 왼쪽 위 기준점을 따라 이동한다. 도형 외곽선과 공격 타이머의 두께는 `config.dart`에서 관리한다.
- `OneSecondGame`은 일시정지와 재개 시 육각형·오각형 파열 효과도 함께 멈추고 재개한다. 미션 결과 화면에는 시트의 보스 여부를 전달한다.

## 4. 커밋과 PR 규칙

- 커밋 메시지는 `feat:`, `fix:`, `chore:`, `docs:`, `refactor:` 접두사를 사용한다. (예: `fix: preserve sheet spawn coordinates without clamping`)
- 브랜치 이름은 작업 성격이 드러나게 짓는다 (`feat/...`, `fix/...`, `chore/...`).
- PR 제목과 본문은 영어로 작성한다.
- 커밋과 PR에 AI 도구 표시(footer, co-author 등)를 넣지 않는다.

### Google Sheets 데이터와 오프라인 실행

실제 시트의 첫 행을 확인했다. 스테이지 탭은 같은 행에 `Stage 숫자`와 열 이름이 있다. `SheetService`는 각 탭의 A:I 범위에서 첫 줄의 앞뒤 공백과 설명 줄을 제외하고 `Missions`, `도형 (Shapes)`, `공격 (Attack)`, `이동 (Move)`, `최초 위치 (Initial X, Initial Y)`, `타임`을 찾는다. 제목만 있는 미션은 별도 플레이 항목으로 만들지 않는다. Special Stage는 기존 무한 모드 진입 방식을 유지한다. `Translations`의 A:H 범위에서 `Key`, `한국어`, `English`, `日本語`, `简体中文`, `繁體中文`, `Français`, `Español`을 사용한다.

`scripts/sync_sheet.py`는 빌드용 원본을 `assets/figureout_sheet.json`에 저장한다. `SheetStore`는 `FigureOutVersion` 탭의 `UpdatedAtUtc`로 버전을 비교한다. 원본 행과 UTC 시각은 하나의 기기 저장 항목으로 관리한다. 다운로드 전후 버전이 다르거나 파싱이 실패하면 기존 데이터가 유지된다. 시트 동기화와 빌드 연결 작업 중 빌드 및 기기 실행은 확인하지 않았다.

## 5. 앱 버전 관리와 TestFlight 업로드

앱 버전은 `pubspec.yaml`의 `version: 1.0.0+N`으로 관리합니다. `+` 뒤의 `N`이 빌드 번호이며 TestFlight/스토어에 올린 빌드와 일치해야 합니다.

### 규칙

- 빌드를 업로드할 때마다 빌드 번호를 1씩 올린다. 이미 업로드된 번호는 다시 쓸 수 없다.
- 빌드 번호는 **릴리스(업로드)를 준비하는 PR이나 커밋**에서만 올린다. 기능 PR에는 넣지 않는다.
- 번호를 올린 변경을 `main`에 머지한 뒤, **그 `main` 기준으로 빌드해서 업로드한다.** 로컬 브랜치에서 빌드하지 않는다.
- 로컬에서만 빌드 번호를 고치고 커밋하지 않은 채로 두지 않는다. GitHub와 TestFlight의 번호가 어긋난다.
- 업로드는 한 번에 한 명이 담당하고, 번호가 겹치지 않도록 업로드 전에 공유한다.
- `pubspec.lock`은 Flutter SDK 버전 차이로 로컬에서 바뀔 수 있다. SDK 버전을 팀이 함께 올릴 때를 제외하고는 커밋하지 않는다.

아래 표는 과거 기록이며 현재 스토어 상태를 보장하지 않는다. 다음 번호는 업로드 전 실제 스토어와 `pubspec.yaml`을 확인해 결정한다.

| 과거 마지막 업로드 빌드 | 당시 다음 업로드 빌드 |
|---|---|
| 82 | 83 |

### 업로드 순서 (Xcode)

먼저 원본 ios/Runner.xcodeproj/project.pbxproj와 기존 서명을 확인한다.
빌드 승인 후 의존성 준비 전에 프로젝트 루트에서
`node scripts/verify-shop-currency.cjs`와
`python3 -B scripts/verify-apple-sdk.py runner`를 실행한다.
원본이 없거나 검사가 실패하면 중단한다.

1. 빌드 번호를 올리는 PR(`chore: bump build number to N`)을 만들고 `main`에 머지한다.
2. `main`을 최신으로 받는다.
   ```bash
   git switch main && git pull origin main
   flutter pub get
   ```
3. `pubspec.yaml`의 `version`이 올릴 번호(`+N`)인지 확인한다.
4. Flutter가 iOS 설정에 버전을 반영하도록 한 번 실행한다. Xcode는 이 값을 읽으므로 생략하면 이전 번호로 올라간다.
   ```bash
   flutter build ios --release --config-only
   ```
5. 원본 Runner 프로젝트와 저장소의 Podfile을 사용한다. 프로젝트 루트에서
   `(cd ios && pod install)`을 실행하고 ios/Runner.xcworkspace를 연다.
   Runner의 Verify Apple SDK 단계에서 아카이브 시 SDK와 중복 등록 기록,
   Shop 여부를 확인한다. Xcode 환경의 PATH에 python3, git, node가 필요하다.
6. 대상 기기를 **Any iOS Device (arm64)** 로 선택한다.
7. 메뉴에서 **Product → Archive**를 실행한다.
8. Organizer에서 Archive의 버전과 빌드 번호가 `1.0.0 (N)`인지 확인한다.
9. App Store Connect에서 같은 빌드가 등록 또는 처리 중인지 먼저 확인한다.
   업로드 승인 후에만 프로젝트 루트에서 다음 명령으로 선택한 아카이브를
   예약한다. 경로는 Organizer에서 확인한 실제 경로로 바꾼다.

   ~~~bash
   python3 -B scripts/archive-guard.py --reserve-archive "/path/to/Runner.xcarchive"
   ~~~

   성공한 경우에만 동일한 아카이브에서 **Distribute App → App Store Connect → Upload**를
   선택한다. Organizer에서 빌드 번호를 자동으로 바꾸지 않는다. 명령 자체는
   업로드하지 않는다. 출력된 예약 ID를 보관한다. 응답 지연 시 재전송하지 않는다.
10. App Store Connect → TestFlight에서 같은 앱·버전·빌드의 등록을 확인한 후
    다음 명령으로 기록을 확정한다. REF와 EVIDENCE_ID를 실제 예약 ID와
    비밀이 아닌 확인 기록 ID로 교체한다. Apple에서 미수신이 확인됐을 때만
    registered 대신 not-received를 사용한다.

    ~~~bash
    python3 -B scripts/release_flow.py resolve REF registered EVIDENCE_ID
    ~~~
11. 위 표의 "마지막 업로드 빌드"를 N으로, 다음 빌드를 N+1로 갱신한다.

> 추후 CI(Fastlane/Codemagic 등)로 자동화하면 빌드 번호를 `--build-number`로 넘기고 `pubspec.yaml`에는 커밋하지 않을 수 있다.

## 6. 알려진 정리 대상

- Dart 파일 이름은 `snake_case`로 통일했다. 추가 파일도 같은 규칙을 적용한다.
- `OneSecondGame`은 플레이 영역, 제스처 및 미션 상태를 관리한다. 좌표 변환은 `functions/play_coordinates.dart`, 경로 교차와 슬라이스 계산은 `functions/gesture_geometry.dart`에 둔다.
- 스테이지와 무한 모드 화면은 `GameWidget`의 포인터 입력을 `OneSecondGame`에 전달한다. 게임은 같은 육각형을 잡은 두 포인터의 거리를 기준으로 확대율을 계산하고, `HexagonShape`는 터치 범위, 체력, 효과음 및 원래 크기로 돌아가는 애니메이션을 관리한다.
- 스테이지와 무한 모드는 `behaviors/movement_command_parser.dart`에서 이동 명령을 해석한다. 도형 제거, 깜빡임 상태, 시간 패널티는 게임에서 관리한다.
- `temp/`의 파일은 대체 구현이 생기면 삭제한다.
