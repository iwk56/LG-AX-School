# 프론트엔드 (LG Care Better 화면)

단일 HTML 화면(Claude Design DC 형식)이에요. 빌드 과정 없이 파일 그대로 서버가 내려줘요.

## 파일
- `ui/LG Care Better.dc.html` : 화면 전체 (탭 8개: Overview, Customer Care, Product Insight, Team Insight, Survey Insight, New Types, Workflow)
- `ui/support.js` : DC 형식 실행 라이브러리 (수정 불필요)
- `ui/assets/` : 제품 이미지

## 백엔드와 합치는 법
백엔드 프로젝트 폴더의 `ui/` 안에 이 파일들을 넣으면 돼요. 백엔드가 `/ui` 로 서비스하고, `/` 접속 시 이 화면으로 이동해요.

## 화면이 부르는 API (백엔드가 제공)
| 메서드 | 경로 | 쓰는 화면 |
| --- | --- | --- |
| GET | /health | 상단 "API 연결됨" |
| GET | /overview, /insights | Overview, Product/Team Insight, 도넛 그래프 |
| GET | /subscriptions, /subscriptions/{id} | Customer Care (고객 목록·상세) |
| POST | /subscriptions/{id}/plan | AI 조치안 생성 |
| POST | /runs/{run_id}/approve | 상담자 승인 (수정한 문구·협업 부서·메모 저장). 반려 API(`POST /runs/{id}/reject`)는 준비돼 있으나 화면 버튼은 아직 없음 |
| GET | /actions | 조치 이력 |
| GET | /survey/eda | Survey Insight |
| GET | /proposals | New Types 목록 |
| POST | /proposals/{id}/approve, /reject | 후보 채택/기각 |
| POST | /solutions/{solution_id}/activate | 솔루션 활성화 (혜택제안은 1회 오퍼 비용·요금 영향 입력) |
| GET | /departments | 부서 목록 |

## 수정 팁
- 화면 문구·색: html 안의 `{{ }}` 값과 `th`(테마) 객체
- SHAP 한글 이름표: html 안 `FLAB` (없는 항목은 팀 사전 `core/data/feature_dictionary.json`으로 자동 보충)
- API 주소: 같은 서버에서 서비스되므로 상대경로. 별도 서버면 html 안 fetch 주소를 바꿔야 해요.
- 화면만 단독 확인은 불가 (API 필요). 백엔드를 먼저 켜세요.

## 2026-10-10 변경 (백엔드 최신 엔진 반영)
- 고객 메시지: 엔진이 합친 알림톡(`messages[]`)을 우선 표시. 합쳐진 묶음의 일부만 선택하면 그 항목은 개별 문구로 표시.
- 승인 시 수정한 문구(`message_text`/`internal_memo`)·협업 부서(`forward_depts`)·수정 여부(`edited`)를 함께 보냄. 고객 발송분은 `part:"customer"`, 협업 전달분은 `part:"internal"`.
- 비용 상한: `plan.limits.cost_limit`(서버가 엔진 규칙으로 계산)을 사용. 샘플(오프라인) 화면의 50,000원은 그대로.
- New Types: 혜택제안 솔루션 카드에 1회 오퍼 비용 입력칸과 요금 영향(없음/증가/감소) 선택 추가.
- 조치 이력: 반려 기록은 "(반려)"로 표시.

## 2026-10-11 변경 (병합)
- Team Insight: 3줄 요약 위에 ✨ AI 해석 표시, 구독영업 콤보 차트 재디자인(겹침 제거).
- 협업 전달: Agent 제안 내부 조치가 없는 고객도 상담자 직접 요청 가능(`POST /subscriptions/{id}/forward`).
- 발송·전달 버튼은 한 번 누르면 잠김(중복 방지). 서버도 같은 조치 중복 기록을 막음.
- 조치 이력(action_log 카드)에 고객 이름, 직접 요청 표시.
- Survey Insight: 카드 3열 정렬.
