# LG 구독 이탈 방지 Agent — 백엔드

더미데이터(30,000 구독)를 DB에 넣고, 위험 고객별로 "무슨 조치를 할지(Rule Engine) → 어떻게 말할지(LLM) → 검증"까지 하는 API 입니다.

```
CSV ─▶ DB ─▶ [컨텍스트 조립] ─▶ [Rule Engine: 후보 솔루션] ─▶ [LLM: 고르고 문구 작성] ─▶ [검증기] ─▶ 계획
                                                                    (실패/키 없음 → 템플릿)           └▶ 승인 시 action_log
```
- LLM 은 Rule Engine 이 통과시킨 **후보 안에서만** 고를 수 있어요(솔루션 카탈로그 화이트리스트).
- `synth_*` 테이블(정답 라벨)은 Agent 가 절대 읽지 않아요(누수 방지).
- "승인"은 실제 발송이 아니라 `action_log` 에 기록만 합니다(시뮬레이션).

## 처음 실행하기 (순서대로)
1. 폴더 안에서 가상환경과 패키지 설치
   ```
   python -m venv .venv
   .venv\Scripts\activate        (Mac/Linux: source .venv/bin/activate)
   pip install -r requirements.txt
   ```
2. 더미데이터 zip 을 풀어서 CSV 12개를 `data_in/` 폴더에 넣기 (customer.csv, subscription.csv …)
3. `.env.example` 을 `.env` 로 복사. 
   - 가장 쉬운 길: `DATABASE_URL` 을 비워 두면 sqlite 파일(churn.db)로 시작해요.
   - PostgreSQL 을 쓰려면: `createdb churn` 후 `DATABASE_URL=postgresql://postgres:비밀번호@localhost:5432/churn`
   - OpenAI 를 쓰려면 `OPENAI_API_KEY=` 에 키 입력 (비워 두면 템플릿 문구로 동작)
4. DB 에 적재 (몇 초~1분)
   ```
   python -m db.load --data data_in --reset
   ```
5. 서버 실행 → 브라우저에서 http://localhost:8000/docs
   ```
   uvicorn api.main:app --reload --port 8000
   ```

## 써 보기
```
curl "http://localhost:8000/subscriptions?risk=HIGH&limit=5"
curl -X POST http://localhost:8000/subscriptions/S000018/plan -H "Content-Type: application/json" -d "{\"use_llm\": true}"
curl -X POST http://localhost:8000/runs/1/approve
curl http://localhost:8000/actions
```

| 엔드포인트 | 설명 |
|---|---|
| GET /health, /stats, /catalog | 상태, 위험도·유형 통계, 유형·솔루션 목록 |
| GET /subscriptions | 목록(위험도 `risk=HIGH,MID`, `type_id=T05`, `q=이름`, 확률 내림차순) |
| GET /subscriptions/{id} | 고객·구독·예측·유형·계산된 특징(features) |
| POST /subscriptions/{id}/plan | Agent 실행(`use_llm` false 면 템플릿) → `run_id` 와 계획 |
| POST /runs/{run_id}/approve | 승인 → action_log 기록(`solution_ids` 로 일부만 가능) |
| GET /actions | 기록 조회 |

계획 응답의 `rule_trace` 에 "왜 이 솔루션이 후보가 됐는지 / 왜 제외됐는지"가 들어 있어요(화면의 근거 표시용).

## 점검
시험은 **PostgreSQL** 에서 합니다(운영과 같은 DB). 시험 전용 DB 를 하나 만들고(이름에 `test` 포함) 주소를 환경변수로 줍니다. 시험은 테이블을 지우고 다시 만들기 때문에, 이름에 `test` 가 없는 DB 에서는 실행을 거부합니다.
```
# Windows PowerShell 예
createdb -U postgres churn_test
$env:TEST_DATABASE_URL="postgresql://postgres:비밀번호@localhost:5432/churn_test"
python -m pytest tests/test_all.py -q                # needs PostgreSQL (TEST_DATABASE_URL, DB name contains "test"); 20 tests. Do not run tests/legacy (old v1, not maintained)
# Linux/Mac: bash scripts/pg_test.sh  (임시 PostgreSQL 을 띄워 시험하고 정리)
python -m scripts.scenario_check                 # (예전 v1 점검 스크립트)
```

## 팀 확정이 필요한 값 [가정]
- **규칙 수치(쿨다운 일수, 비용 상한 비율, 최대 조치 수 등)는 `core/config.yaml` 의 `rules` 에서 바꿉니다.** 예전 문서에 있던 `.env` 의 `COOLDOWN_DAYS`·`COST_CAP` 등은 현재 엔진에서 쓰지 않습니다(예전 v1 코드 전용).
- 모델: 기본은 `core/config.yaml` 의 `llm.model`(메인 Agent, 현재 gpt-5.4-nano — 공식 페이지에 deprecated 표시, 운영 모델은 팀 결정 필요), `.env` 의 `OPENAI_MODEL` 에 값을 넣으면 그 모델이 우선.
- 솔루션별 발동 조건·오퍼 비용은 `core/data/solution_catalog.json`. 신규로 채택한 혜택제안은 활성화할 때 사람이 비용·요금 영향을 입력합니다.

## 구조
```
config.py            설정(.env)
db/                  schema.py(테이블) · load.py(적재) · conn.py(sqlite/postgres 공통 어댑터)
agent/               context.py(입력 조립) · rules.py(Rule Engine) · prompts.py · llm.py · validator.py · service.py
api/                 handlers.py(로직) · main.py(FastAPI)
data/catalog/        solution_catalog.json (유형 10 · 솔루션 36)
tools/build_catalog.py  엑셀(유형요약) → 카탈로그 JSON
```

## UI 연결 (Care Connect AI)
`Care Connect AI.dc.html` 을 기존 UI 폴더(support.js, assets/ 가 있는 곳)에 덮어쓰면 돼요.
1. 서버를 먼저 켭니다 (`uvicorn api.main:app --port 8000`).
2. UI 파일을 열면 상단에 "API 연결됨"이 보여요. 서버가 꺼져 있으면 "API 오프라인 · 샘플 데이터"로 예전 가짜 데이터 화면이 나와요.
3. 흐름: Customer Risk & Action 탭 → 고객 선택 → [AI 추천 생성] → 항목 체크 → [조치 승인] → Workflow 탭 action_log 에 기록.
- API 주소를 바꾸려면 UI 파일 위쪽의 `API_BASE` 한 줄만 고치세요. 다른 주소(예: Live Server 5500 포트)에서 열 때는 `.env` 의 `ALLOWED_ORIGINS` 에 그 주소를 추가하세요.
- Overview 탭의 숫자·그래프는 아직 샘플 데이터예요(요약 API가 없음).

## 화면(UI) 열기
서버를 켠 뒤 브라우저에서 `http://localhost:8000/` 을 열면 `ui/` 폴더의 LG Care Better 화면이 자동으로 뜹니다.
터널(trycloudflare) 주소도 `localhost:8000` 을 가리키면 같은 주소 루트에서 화면이 열려요.

## 팀원 Agent 통합 (2026-10-10)

- `core/` = 팀원 `churn_agent.zip` 을 **수정 없이** 그대로 넣은 폴더(Rule Engine v3 · 검증기 · 템플릿 폴백 · 설문 후보 에이전트). 새 버전을 받으면 이 폴더만 교체한다.
- `api/engine.py` = core 엔진을 우리 DB·화면에 잇는 어댑터(입력 조립, LLM 호출, 화면용 응답 변환). `agent_v1/` 은 이전 엔진(화면 상세 조회용 컨텍스트만 계속 사용).
- 예측 데이터는 xgb 모델 결과(`churn_prediction.csv`, `churn_prediction_type.csv`)로 교체. 설문 합성 데이터는 `survey_*.csv`.
- 화면 탭 추가: **Survey Insight**(설문 집계), **New Types**(신규 유형 후보 검토·채택·기각·활성화).
- 후보 만들기: `python scripts/make_candidates.py --in data_in --provider mock` (실제 LLM: `--provider openai`, `OPENAI_API_KEY` 필요. 모델은 `core/config.yaml` 의 `llm.candidate_model` = gpt-5.4-mini).
- LLM_MODE: `auto`(키 있으면 OpenAI) · `template`(템플릿만) · `mock`(검증용 모의 LLM).
- 한계: 모든 데이터는 합성 데이터이며 후보 에이전트·모델 성능은 순환 검증이다. 새 유형은 모델 재학습 전에는 예측에 나오지 않는다.

## 2026-10-10 업데이트 (프론트·백엔드 연동 정리)
- **승인/반려**: `POST /runs/{id}/approve` 는 선택 필드(`part`, `message_text`, `internal_memo`, `forward_depts`, `decision_note`, `edited`)를 더 받고 `action_log` 에 저장합니다(예전처럼 `solution_ids` 만 보내도 동작). `POST /runs/{id}/reject`(사유 필수)는 `status='반려'` 로 기록하며 쿨다운·비용 누계에 세지 않습니다. 화면에는 아직 반려 버튼이 없어 API 만 준비된 상태입니다.
- **조치 시각**: `action_log.created_at` 은 예측 기준일(시뮬레이션의 '오늘') + 현재 시각입니다.
- **한도**: 계획 응답에 `plan.limits`(엔진이 계산한 비용 상한 등)가 들어가고 화면은 이 값을 씁니다.
- **신규 솔루션 활성화**: 혜택제안은 `offer_cost` 필수, `fee_impact`(없음/증가/감소) 선택.
- **DB**: `action_log` 에 `decision_note`, `forward_depts`, `memo_edited_yn` 추가. 서버를 켜면 기존 DB 에 컬럼이 자동으로 덧붙고 데이터는 그대로입니다.
- **/health**: 실제 엔진의 LLM 상태(`llm_status`: ready | mock | unavailable)를 보여 줍니다.
