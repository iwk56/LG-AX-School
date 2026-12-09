# 백엔드 (FastAPI + Agent + DB)

## 폴더
- `api/` : FastAPI (main.py 라우트, handlers.py, engine.py=Agent 연결, proposals.py=신규유형 승인, reports.py=집계)
- `core/` : 팀원 Agent 원본 (규칙 엔진, LLM, 검증기, 폴백, 설문·후보 에이전트). 팀원이 새 버전을 주면 이 폴더만 교체
- `agent_v1/` : 이전 엔진. 지금 쓰이는 부분은 `context.py`(화면용 고객 상세)와 `service.py` 의 `save_run`·`approve_run`·`reject_run` 뿐이고, 나머지(rules·prompts·llm·validator)는 조치 생성에 쓰이지 않음 (지우지 말 것 — 정리는 별도 결정)
- `db/` : DB 연결·스키마·적재 (PostgreSQL, 테스트는 sqlite)
- `scripts/make_candidates.py` : 설문 → 신규 유형 후보 생성 (mock | openai)
- `tests/` : 단위 테스트 20개. **PostgreSQL 필수** — `TEST_DATABASE_URL`(이름에 test 포함) 지정 후 `python -m pytest tests/test_all.py -q` (`tests/legacy` 는 실행하지 않음; Linux/Mac 은 `bash scripts/pg_test.sh`)
- `config.py`, `.env.example` : 설정 (실제 `.env` 는 각자 만들고 공유 금지)
- `ui/` : 프론트엔드 폴더 (별도 zip)

## 실행
1. `pip install -r requirements.txt` (후보 생성까지 하면 pandas numpy openai 필요)
2. `.env.example` 을 `.env` 로 복사하고 DATABASE_URL, OPENAI_API_KEY 입력
3. 데이터 CSV(별도 zip)를 `data_in/data_out/` 에 넣고 `python -m db.load --data data_in\data_out --reset`
4. `python scripts/make_candidates.py --in data_in\data_out --provider mock`  (openai: `--provider openai --runs 3`, 모델은 core/config.yaml 의 llm.candidate_model)
5. `uvicorn api.main:app --port 8000`  → http://127.0.0.1:8000/docs

## 모델
- 모델명은 `core/config.yaml` 의 `llm` 한 곳에서 관리: `model`(조치 문구, gpt-5.4-nano) · `candidate_model`(후보 생성, gpt-5.4-mini). `.env` 의 `OPENAI_MODEL` 에 값을 넣으면 조치 문구 모델만 그 값으로 덮어씀. 키가 없으면 템플릿.
- 규칙 수치(쿨다운·비용 상한·최대 조치 수)는 `core/config.yaml` 의 `rules`. `.env` 의 옛 수치는 효과 없음.

## 주의
- `db.load --reset` 은 신규유형 승인 기록·실행 이력을 지워요.
- 모든 데이터는 합성 데이터. 발송은 시뮬레이션 (action_log 기록만).
- API 목록은 프론트엔드 zip의 FRONTEND_README.md 참고.

## 추가된 기능 (팀원 최신 백엔드 + 서성민 작업 병합, 2026-10-11)
- `api/ai_summary.py` : Team Insight 3줄 요약을 LLM으로 해석(검증 실패·키 없음이면 규칙 문장 그대로). 모델 `SUMMARY_MODEL`(기본 gpt-5.4-mini), 끄려면 `SUMMARY_MODE=off`. 발표 전 `python -m api.ai_summary` 로 미리 만들어 두면 빠름(`.ai_summary_cache.json`).
- `POST /subscriptions/{id}/forward` : Agent 제안 없이 상담자가 직접 요청한 협업 전달을 `action_log` 에 `solution_id='MANUAL'`, `message_kind='직접 요청'` 으로 저장(부서는 `forward_depts`).
- 중복 방지 : 같은 고객에게 같은 조치(같은 대상)는 run 이 달라도 한 번만 기록(`approve_run`). 반려·직접 요청 기록은 세지 않음.
- `GET /actions` 응답에 `customer_name` 추가.
- 테스트 22개(기존 20 + 직접 요청 저장 · 중복 방지 2). PostgreSQL 필수는 그대로.
