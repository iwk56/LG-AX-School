-- ============================================================
-- 구독 이탈 방지 AI Agent : 데이터 스키마 DDL (PostgreSQL 기준)
-- 모든 데이터는 가설 기반 synthetic data (실제 LG전자 데이터 아님)
--
-- 이식성 규칙 (Oracle/PostgreSQL 공용 부분집합)
--  * 이름은 소문자 snake_case, 예약어(date, user, level, comment, number, size) 미사용
--  * ENUM 대신 VARCHAR + CHECK, 플래그는 CHAR(1) 'Y'/'N'
--  * 날짜는 DATE/TIMESTAMP, 기본키 자동생성은 IDENTITY
--  * JSON은 TEXT로 저장, 결측은 항상 NULL (빈 문자열 사용 금지)
-- 생성 순서: 참조 테이블 → 핵심 테이블 → 이벤트 테이블 → 결과 테이블 → 합성 정답 테이블
-- ============================================================

-- ---------- 1. 참조(마스터) 테이블 ----------

CREATE TABLE product_profile (
    product_category        VARCHAR(20)  PRIMARY KEY,           -- 예: 의류관리기, 건조기, 냉장고, 세탁기, 에어컨, 정수기
    contract_structure      VARCHAR(10)  NOT NULL CHECK (contract_structure IN ('구독형', '렌탈형')),
    fee_min                 NUMERIC(10,0) NOT NULL,             -- 월 요금 하한 [가정]
    fee_max                 NUMERIC(10,0) NOT NULL,             -- 월 요금 상한 [가정]
    contract_months         SMALLINT     NOT NULL,              -- 제품별 계약기간(개월): 60/72/60/72/60/48 [확정]
    care_included_default   CHAR(1)      NOT NULL CHECK (care_included_default IN ('Y', 'N')),
    visit_interval_months   SMALLINT,                           -- 정기점검 주기(개월), 방문관리 없으면 NULL
    base_fault_rate_monthly NUMERIC(6,4) NOT NULL,              -- 월 고장 접수 기본 확률 [가정]
    base_usage_per_week     NUMERIC(6,2) NOT NULL,              -- 주당 가동 횟수 기본값 [가정]
    subscriber_weight       NUMERIC(5,4) NOT NULL               -- 더미 생성 시 제품 비중 [가정]
);

CREATE TABLE care_manager (
    manager_id    VARCHAR(10) PRIMARY KEY,
    manager_name  VARCHAR(50) NOT NULL,
    region_sido   VARCHAR(20) NOT NULL,
    active_yn     CHAR(1)     NOT NULL DEFAULT 'Y' CHECK (active_yn IN ('Y', 'N'))
);

CREATE TABLE churn_type (
    type_id           VARCHAR(4)   PRIMARY KEY,                 -- '1-1' ... '5-2', '6'
    parent_type_no    SMALLINT     NOT NULL CHECK (parent_type_no BETWEEN 1 AND 6),
    parent_type_name  VARCHAR(40)  NOT NULL,
    type_name         VARCHAR(60)  NOT NULL,
    description       VARCHAR(300)
);

CREATE TABLE solution_catalog (
    solution_id        VARCHAR(10)  PRIMARY KEY,                -- 예: 'S-1-1-A'
    type_id            VARCHAR(4)   NOT NULL REFERENCES churn_type (type_id),
    solution_category  VARCHAR(10)  NOT NULL CHECK (solution_category IN ('정보제공', '담당자조치', '혜택제안', '제품조치')),
    solution_name      VARCHAR(60)  NOT NULL,
    solution_detail    VARCHAR(300),
    offer_cost         NUMERIC(10,0) NOT NULL DEFAULT 0,        -- 오퍼 비용 상한 판정에 쓰는 원가 [가정]
    message_hint       VARCHAR(300),                            -- LLM 메시지 작성 시 참고 문구
    active_yn          CHAR(1)      NOT NULL DEFAULT 'Y' CHECK (active_yn IN ('Y', 'N'))
);

-- ---------- 2. 핵심 테이블 ----------

CREATE TABLE customer (
    customer_id          VARCHAR(10) PRIMARY KEY,               -- 예: C000001
    customer_name        VARCHAR(50) NOT NULL,                  -- 가상 이름
    age_group            VARCHAR(10) NOT NULL CHECK (age_group IN ('20대', '30대', '40대', '50대', '60대이상')),
    region_sido          VARCHAR(20) NOT NULL,
    joined_at            DATE        NOT NULL,                  -- 최초 가입일
    thinq_app_installed  CHAR(1)     NOT NULL CHECK (thinq_app_installed IN ('Y', 'N')),
    push_consent_yn      CHAR(1)     NOT NULL CHECK (push_consent_yn IN ('Y', 'N'))  -- 앱 알림 수신 동의
);

CREATE TABLE subscription (
    subscription_id            VARCHAR(12)  PRIMARY KEY,        -- 예: S000001
    customer_id                VARCHAR(10)  NOT NULL REFERENCES customer (customer_id),
    product_category           VARCHAR(20)  NOT NULL REFERENCES product_profile (product_category),
    model_name                 VARCHAR(40)  NOT NULL,
    model_discontinued_yn      CHAR(1)      NOT NULL DEFAULT 'N' CHECK (model_discontinued_yn IN ('Y', 'N')),
    start_date                 DATE         NOT NULL,
    contract_months            SMALLINT     NOT NULL,
    mandatory_months           SMALLINT     NOT NULL,           -- 의무사용기간(개월)
    end_date                   DATE         NOT NULL,
    monthly_fee                NUMERIC(10,0) NOT NULL,
    registration_fee           NUMERIC(10,0) NOT NULL DEFAULT 0,
    registration_fee_waived_yn CHAR(1)      NOT NULL CHECK (registration_fee_waived_yn IN ('Y', 'N')),
    care_type                  VARCHAR(10)  NOT NULL CHECK (care_type IN ('방문관리', '자가관리', '없음')),
    care_auto_renew_yn         CHAR(1)      NOT NULL CHECK (care_auto_renew_yn IN ('Y', 'N')),
    care_renewal_date          DATE,                            -- 케어 자동갱신일, 케어 없으면 NULL
    promo_discount_amount      NUMERIC(10,0) NOT NULL DEFAULT 0,
    promo_end_date             DATE,                            -- 프로모션 없으면 NULL
    contract_channel           VARCHAR(10)  NOT NULL CHECK (contract_channel IN ('대면', '비대면')),
    initial_setup_completed_yn CHAR(1)      NOT NULL CHECK (initial_setup_completed_yn IN ('Y', 'N')),
    care_manager_id            VARCHAR(10)  REFERENCES care_manager (manager_id),
    status                     VARCHAR(10)  NOT NULL DEFAULT '활성' CHECK (status IN ('활성', '해지접수', '해지완료'))
);
CREATE INDEX ix_subscription_customer ON subscription (customer_id);
CREATE INDEX ix_subscription_product  ON subscription (product_category);

-- ---------- 3. 이벤트 테이블 ----------

CREATE TABLE usage_thinq (                                      -- 주 단위 집계 (일 단위 로그 아님)
    usage_id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    subscription_id     VARCHAR(12) NOT NULL REFERENCES subscription (subscription_id),
    week_start_date     DATE        NOT NULL,
    run_count           SMALLINT    NOT NULL DEFAULT 0,         -- 제품 가동 횟수
    run_minutes         INTEGER     NOT NULL DEFAULT 0,
    app_login_days      SMALLINT    NOT NULL DEFAULT 0 CHECK (app_login_days BETWEEN 0 AND 7),
    distinct_feature_cnt SMALLINT   NOT NULL DEFAULT 0,         -- 사용한 고유 기능 종류 수
    remote_control_cnt  SMALLINT    NOT NULL DEFAULT 0,
    CONSTRAINT uq_usage_week UNIQUE (subscription_id, week_start_date)
);

CREATE TABLE care_visit (                                       -- 방문관리·A/S·설치 이벤트 통합
    visit_id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    subscription_id     VARCHAR(12) NOT NULL REFERENCES subscription (subscription_id),
    manager_id          VARCHAR(10) REFERENCES care_manager (manager_id),
    visit_type          VARCHAR(10) NOT NULL CHECK (visit_type IN ('정기점검', 'AS수리', '이전설치', '최초설치')),
    scheduled_date      DATE        NOT NULL,
    completed_date      DATE,                                   -- 미완료면 NULL
    visit_status        VARCHAR(10) NOT NULL CHECK (visit_status IN ('완료', '지연완료', '취소', '미이행', '예정')),
    reschedule_cnt      SMALLINT    NOT NULL DEFAULT 0,
    symptom_code        VARCHAR(10),                            -- AS수리일 때만 값 존재
    repeat_symptom_yn   CHAR(1)     NOT NULL DEFAULT 'N' CHECK (repeat_symptom_yn IN ('Y', 'N')),
    parts_delay_yn      CHAR(1)     NOT NULL DEFAULT 'N' CHECK (parts_delay_yn IN ('Y', 'N')),
    repair_days         SMALLINT,                               -- 접수~수리 완료 소요일, AS수리만
    satisfaction_score  SMALLINT CHECK (satisfaction_score BETWEEN 1 AND 5)  -- 응답 안 한 경우 NULL
);
CREATE INDEX ix_care_visit_sub ON care_visit (subscription_id, scheduled_date);

CREATE TABLE voc_contact (
    voc_id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    subscription_id     VARCHAR(12) NOT NULL REFERENCES subscription (subscription_id),
    contact_date        DATE        NOT NULL,
    channel             VARCHAR(10) NOT NULL CHECK (channel IN ('앱', '전화', '챗봇')),
    category            VARCHAR(20) NOT NULL CHECK (category IN (
                            '요금문의', '총비용문의', '위약금문의', '해지문의', '사용법문의',
                            '재방문요청', '담당자교체요청', '갱신문의', '이사문의', '등록비문의',
                            '자동갱신문의', '응대불만', '기타')),
    repeat_contact_yn   CHAR(1)     NOT NULL DEFAULT 'N' CHECK (repeat_contact_yn IN ('Y', 'N')),  -- 동일 카테고리 14일 내 재문의
    resolved_yn         CHAR(1)     NOT NULL CHECK (resolved_yn IN ('Y', 'N')),
    response_hours      NUMERIC(6,1),                           -- 최초 응답까지 시간, 미응답이면 NULL
    sentiment_score     NUMERIC(3,2) CHECK (sentiment_score BETWEEN -1 AND 1),  -- 선택 컬럼
    summary_text        VARCHAR(500)                            -- 선택 컬럼 (가상 문의 요약)
);
CREATE INDEX ix_voc_sub ON voc_contact (subscription_id, contact_date);

CREATE TABLE payment (
    payment_id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    subscription_id     VARCHAR(12) NOT NULL REFERENCES subscription (subscription_id),
    billing_month       DATE        NOT NULL,                   -- 해당 월 1일
    billed_amount       NUMERIC(10,0) NOT NULL,
    discount_amount     NUMERIC(10,0) NOT NULL DEFAULT 0,
    paid_amount         NUMERIC(10,0),                          -- 미납이면 NULL
    due_date            DATE        NOT NULL,
    paid_date           DATE,                                   -- 미납이면 NULL
    payment_status      VARCHAR(10) NOT NULL CHECK (payment_status IN ('정상', '연체', '미납')),
    CONSTRAINT uq_payment_month UNIQUE (subscription_id, billing_month)
);

CREATE TABLE notice_log (                                       -- 앱 안내 발송·열람 이력
    notice_id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    subscription_id     VARCHAR(12) NOT NULL REFERENCES subscription (subscription_id),
    notice_type         VARCHAR(10) NOT NULL CHECK (notice_type IN ('갱신안내', '자동갱신고지', '등록비안내', '사용팁', '계약조건안내')),
    sent_at             TIMESTAMP   NOT NULL,
    opened_at           TIMESTAMP                               -- 미열람이면 NULL
);
CREATE INDEX ix_notice_sub ON notice_log (subscription_id, sent_at);

-- ---------- 4. 예측·조치 결과 테이블 ----------

CREATE TABLE churn_prediction (                                 -- 전 구독 사전 계산 결과 (목록 화면용)
    prediction_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    subscription_id     VARCHAR(12) NOT NULL REFERENCES subscription (subscription_id),
    as_of_date          DATE        NOT NULL,
    churn_probability   NUMERIC(5,4) NOT NULL CHECK (churn_probability BETWEEN 0 AND 1),
    risk_level          VARCHAR(4)  NOT NULL CHECK (risk_level IN ('HIGH', 'MID', 'LOW')),
    model_version       VARCHAR(20) NOT NULL,
    created_at          TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_prediction UNIQUE (subscription_id, as_of_date, model_version)
);
CREATE INDEX ix_prediction_risk ON churn_prediction (risk_level, churn_probability);

CREATE TABLE churn_prediction_type (                            -- 예측 1건당 이탈 유형 1~3개
    prediction_id       BIGINT      NOT NULL REFERENCES churn_prediction (prediction_id),
    type_rank           SMALLINT    NOT NULL CHECK (type_rank BETWEEN 1 AND 3),
    type_id             VARCHAR(4)  NOT NULL REFERENCES churn_type (type_id),
    contribution_share  NUMERIC(5,4) NOT NULL CHECK (contribution_share BETWEEN 0 AND 1),
    top_features_json   TEXT,                                   -- [{"feature":..,"value":..,"shap":..}, ...]
    PRIMARY KEY (prediction_id, type_rank),
    CONSTRAINT uq_prediction_type UNIQUE (prediction_id, type_id)
);

CREATE TABLE action_log (                                       -- 조치 시뮬레이션 이력 (쿨다운 판정 기준)
    action_id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    action_batch_id     VARCHAR(20) NOT NULL,                   -- 한 번의 버튼 클릭으로 생긴 조치 묶음
    subscription_id     VARCHAR(12) NOT NULL REFERENCES subscription (subscription_id),
    prediction_id       BIGINT      REFERENCES churn_prediction (prediction_id),
    type_id             VARCHAR(4)  NOT NULL REFERENCES churn_type (type_id),
    solution_id         VARCHAR(10) NOT NULL REFERENCES solution_catalog (solution_id),
    action_category     VARCHAR(10) NOT NULL CHECK (action_category IN ('정보제공', '담당자조치', '혜택제안', '제품조치')),
    message_text        VARCHAR(1000),
    offer_cost          NUMERIC(10,0) NOT NULL DEFAULT 0,
    risk_prob_at_action NUMERIC(5,4),
    action_status       VARCHAR(10) NOT NULL DEFAULT '제안됨' CHECK (action_status IN ('제안됨', '조치완료')),
    channel             VARCHAR(30) NOT NULL DEFAULT 'ThinQ앱(시뮬레이션)',
    created_at          TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_by          VARCHAR(30),
    completed_at        TIMESTAMP
);
CREATE INDEX ix_action_sub ON action_log (subscription_id, created_at);

-- ---------- 5. 합성 정답 테이블 (모델 입력에 사용 금지 영역 포함) ----------

CREATE TABLE synth_churn_label (                                -- 학습용 정답: 기준일 후 30일 내 해지 접수 여부
    subscription_id       VARCHAR(12) PRIMARY KEY REFERENCES subscription (subscription_id),
    as_of_date            DATE        NOT NULL,
    churn_30d             SMALLINT    NOT NULL CHECK (churn_30d IN (0, 1)),
    cancel_requested_date DATE                                  -- 이탈이면 기준일 다음날~30일 사이 날짜
);

CREATE TABLE synth_truth_type (                                 -- 검증용 정답: 생성 시 활성화한 유형 (학습·추론에 사용 금지)
    subscription_id     VARCHAR(12) NOT NULL REFERENCES subscription (subscription_id),
    type_id             VARCHAR(4)  NOT NULL REFERENCES churn_type (type_id),
    activation_strength NUMERIC(3,2) NOT NULL CHECK (activation_strength BETWEEN 0 AND 1),
    is_primary_yn       CHAR(1)     NOT NULL CHECK (is_primary_yn IN ('Y', 'N')),
    PRIMARY KEY (subscription_id, type_id)
);
