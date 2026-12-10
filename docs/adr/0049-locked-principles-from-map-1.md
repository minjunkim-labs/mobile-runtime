---
status: accepted
date: 2026-12-10
---

# ADR-0049: 지도 #1에서 잠근 원칙

새 결정이 아니다. 닫힌 [MVP 지도 #1](https://github.com/minjunkim-labs/mobile-runtime/issues/1)이 「확정 원칙(사전 논의에서 잠금, 재논의 금지)」으로 적은 원칙을 닫힌 Issue 밖에도 두려고 옮겨 적는다. 전에는 `docs/agents/domain.md`가 그중 넷의 이름만 들었다.

## 원칙

#1 본문의 문장을 그대로 옮긴다.

- Orchestrate, don't replace — simctl/xcodebuild/avdmanager/adb 위에 얹는다.
- Discover → Resolve → Validate → Override. mobile.yml은 추론 불가(Tier 3) 정보만.
- 요구사항 3계층: Tier 1 선언 파일 파싱 / Tier 2 호환성 매트릭스 / Tier 3 mobile.yml.
- Rule of Two: iOS/Android 각각 구현 후 공통 abstraction 추출.
- V1은 detect/validate만. 자동 설치는 V2.
- Xcode는 package+version 모델로 취급하지 않는다.

「자동 설치는 V2」는 자동 프로비저닝 금지로 읽는다. [ADR-0009](0009-activate-project-toolchains-without-provisioning.md)는 이미 설치된 프로젝트 툴체인을 고르는 일이 바꾸지 않는 Resolve 작업이라고 밝혔다. 없는 도구를 설치하거나 설정을 신뢰하는 일은 여전히 프로비저닝이다.

## 결과

이 원칙과 어긋나는 결과는 실수가 아니라 다시 여는 결정이다. 어긋나면 조용히 덮지 않고 드러낸다(`docs/agents/domain.md` 「Flag ADR conflicts」).
