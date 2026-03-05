-- =============================================================
-- 绩效考核系统 PostgreSQL 数据库 Schema
-- 系统：人人账本 绩效考核 AI Agent
-- 版本：1.0.0
-- =============================================================

-- 启用 UUID 扩展
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- =============================================================
-- 1. 基础数据表
-- =============================================================

-- 部门表
CREATE TABLE departments (
    dept_id         VARCHAR(20) PRIMARY KEY,
    dept_name       VARCHAR(100) NOT NULL,
    parent_dept_id  VARCHAR(20) REFERENCES departments(dept_id),
    dept_head_id    VARCHAR(20),                        -- 部门负责人员工ID（外键延迟建立）
    cost_center     VARCHAR(50),                        -- 成本中心编码
    is_active       BOOLEAN DEFAULT TRUE,
    created_at      TIMESTAMPTZ DEFAULT NOW(),
    updated_at      TIMESTAMPTZ DEFAULT NOW()
);

COMMENT ON TABLE departments IS '部门信息表';

-- 员工基本信息表
CREATE TABLE employees (
    employee_id     VARCHAR(20) PRIMARY KEY,
    name            VARCHAR(50) NOT NULL,
    dept_id         VARCHAR(20) NOT NULL REFERENCES departments(dept_id),
    position        VARCHAR(100),                       -- 岗位名称
    job_level       VARCHAR(20),                        -- 职级，如 P4/P5/M1
    job_grade       INTEGER,                            -- 薪资等级
    hire_date       DATE NOT NULL,
    termination_date DATE,                              -- 离职日期，NULL 表示在职
    employment_type VARCHAR(20) DEFAULT 'full_time',    -- full_time/part_time/contract
    wecom_userid    VARCHAR(50) UNIQUE,                 -- 企业微信 UserID
    email           VARCHAR(100),
    erp_employee_id VARCHAR(50),                        -- 用友/金蝶员工编号
    is_active       BOOLEAN DEFAULT TRUE,
    created_at      TIMESTAMPTZ DEFAULT NOW(),
    updated_at      TIMESTAMPTZ DEFAULT NOW()
);

COMMENT ON TABLE employees IS '员工基本信息表，同步自用友/金蝶 ERP';
COMMENT ON COLUMN employees.wecom_userid IS '企业微信用户ID，用于消息推送';
COMMENT ON COLUMN employees.erp_employee_id IS '用友或金蝶系统中的员工编号';

-- 延迟建立部门负责人外键
ALTER TABLE departments
    ADD CONSTRAINT fk_dept_head
    FOREIGN KEY (dept_head_id) REFERENCES employees(employee_id);

-- =============================================================
-- 2. 考核配置表
-- =============================================================

-- 考核周期表
CREATE TABLE performance_periods (
    period_id       UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    period_name     VARCHAR(50) NOT NULL,               -- 如 "2024Q3"
    period_type     VARCHAR(10) NOT NULL,               -- 'quarterly' / 'annual'
    year            INTEGER NOT NULL,
    quarter         INTEGER CHECK (quarter BETWEEN 1 AND 4),
    start_date      DATE NOT NULL,
    end_date        DATE NOT NULL,
    status          VARCHAR(20) DEFAULT 'draft',        -- draft/open/calculating/reviewing/closed
    created_by      VARCHAR(20),                        -- HR 操作员 ID
    created_at      TIMESTAMPTZ DEFAULT NOW(),
    updated_at      TIMESTAMPTZ DEFAULT NOW(),
    CONSTRAINT uq_period UNIQUE (year, quarter, period_type)
);

COMMENT ON TABLE performance_periods IS '考核周期定义表';
COMMENT ON COLUMN performance_periods.status IS 'draft=草稿,open=数据录入中,calculating=计算中,reviewing=审核中,closed=已归档';

-- KPI 指标定义表
CREATE TABLE kpi_metrics (
    metric_id       UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    metric_code     VARCHAR(50) NOT NULL UNIQUE,
    metric_name     VARCHAR(100) NOT NULL,
    metric_type     VARCHAR(20) NOT NULL,               -- 'quantitative'(定量) / 'qualitative'(定性)
    unit            VARCHAR(20),                        -- 单位：%、元、次、分等
    description     TEXT,
    calculation_hint TEXT,                              -- AI 计算提示
    is_active       BOOLEAN DEFAULT TRUE,
    created_at      TIMESTAMPTZ DEFAULT NOW()
);

COMMENT ON TABLE kpi_metrics IS 'KPI 指标定义表';

-- 考核方案配置表（定义哪些部门用哪些指标、权重）
CREATE TABLE appraisal_schemes (
    scheme_id       UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    scheme_name     VARCHAR(100) NOT NULL,
    period_id       UUID NOT NULL REFERENCES performance_periods(period_id),
    dept_id         VARCHAR(20) REFERENCES departments(dept_id),  -- NULL 表示全公司通用
    position_pattern VARCHAR(100),                      -- 适用岗位匹配模式（正则）
    metric_id       UUID NOT NULL REFERENCES kpi_metrics(metric_id),
    weight          DECIMAL(5,4) NOT NULL CHECK (weight > 0 AND weight <= 1),
    target_value    DECIMAL(15,4),                      -- 目标值
    max_score       DECIMAL(5,2) DEFAULT 120,           -- 上限分数
    created_at      TIMESTAMPTZ DEFAULT NOW(),
    CONSTRAINT uq_scheme_metric UNIQUE (scheme_id, metric_id)
);

COMMENT ON TABLE appraisal_schemes IS '考核指标权重配置表';

-- 绩效等级定义表
CREATE TABLE performance_grade_configs (
    config_id       UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    period_id       UUID NOT NULL REFERENCES performance_periods(period_id),
    grade_code      VARCHAR(5) NOT NULL,                -- S/A/B/C/D
    grade_name      VARCHAR(20) NOT NULL,               -- 卓越/优秀/达成/部分达成/未达成
    score_min       DECIMAL(6,2) NOT NULL,
    score_max       DECIMAL(6,2) NOT NULL,
    bonus_multiplier DECIMAL(4,2) NOT NULL,             -- 奖金系数
    forced_dist_min DECIMAL(5,4) DEFAULT 0,             -- 强制分布最小比例
    forced_dist_max DECIMAL(5,4) DEFAULT 1,             -- 强制分布最大比例
    display_order   INTEGER,
    CONSTRAINT uq_grade UNIQUE (period_id, grade_code),
    CONSTRAINT chk_score_range CHECK (score_min < score_max)
);

COMMENT ON TABLE performance_grade_configs IS '绩效等级定义与强制分布配置';

-- =============================================================
-- 3. 业绩数据录入表
-- =============================================================

-- 员工 KPI 原始数据表（来自 Excel 上报 + ERP 系统）
CREATE TABLE kpi_raw_data (
    data_id         UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    period_id       UUID NOT NULL REFERENCES performance_periods(period_id),
    employee_id     VARCHAR(20) NOT NULL REFERENCES employees(employee_id),
    metric_id       UUID NOT NULL REFERENCES kpi_metrics(metric_id),
    actual_value    DECIMAL(15,4),                      -- 实际完成值
    target_value    DECIMAL(15,4),                      -- 本人目标值（允许个性化）
    data_source     VARCHAR(50),                        -- 数据来源：excel/erp/manual
    source_file     VARCHAR(500),                       -- 来源文件路径/URL
    input_by        VARCHAR(20),                        -- 录入人
    verified        BOOLEAN DEFAULT FALSE,              -- 是否已核实
    verified_by     VARCHAR(20),
    notes           TEXT,
    created_at      TIMESTAMPTZ DEFAULT NOW(),
    updated_at      TIMESTAMPTZ DEFAULT NOW(),
    CONSTRAINT uq_kpi_data UNIQUE (period_id, employee_id, metric_id)
);

COMMENT ON TABLE kpi_raw_data IS '员工 KPI 原始数据表';

-- =============================================================
-- 4. 绩效计算结果表
-- =============================================================

-- 员工绩效计算结果主表
CREATE TABLE performance_records (
    record_id           UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    period_id           UUID NOT NULL REFERENCES performance_periods(period_id),
    employee_id         VARCHAR(20) NOT NULL REFERENCES employees(employee_id),
    dept_id             VARCHAR(20) NOT NULL REFERENCES departments(dept_id),

    -- KPI 分数
    kpi_score           DECIMAL(6,2),                   -- 综合 KPI 得分
    kpi_score_detail    JSONB,                          -- 各指标分项得分 {"metric_id": score, ...}

    -- 等级评定
    grade_code          VARCHAR(5),                     -- S/A/B/C/D
    grade_name          VARCHAR(20),
    grade_by_ai         VARCHAR(5),                     -- AI 建议等级
    grade_adjusted      BOOLEAN DEFAULT FALSE,          -- 是否经人工调整
    grade_adjust_reason TEXT,                           -- 调整原因

    -- 工作时长调整
    working_days_in_period  INTEGER,                    -- 考核期内实际在职天数
    total_days_in_period    INTEGER,                    -- 考核期总天数
    proration_ratio         DECIMAL(5,4) DEFAULT 1.0,   -- 折算比例

    -- 奖金分配
    base_salary_monthly DECIMAL(12,2),                  -- 月薪基数（来自 ERP）
    bonus_base          DECIMAL(12,2),                  -- 奖金基数（计算中间值）
    bonus_allocated     DECIMAL(12,2),                  -- 分配奖金金额

    -- 状态
    status              VARCHAR(20) DEFAULT 'draft',    -- draft/confirmed/notified
    calculated_at       TIMESTAMPTZ,
    confirmed_at        TIMESTAMPTZ,
    confirmed_by        VARCHAR(20),
    notified_at         TIMESTAMPTZ,

    created_at          TIMESTAMPTZ DEFAULT NOW(),
    updated_at          TIMESTAMPTZ DEFAULT NOW(),
    CONSTRAINT uq_performance_record UNIQUE (period_id, employee_id)
);

COMMENT ON TABLE performance_records IS '员工绩效计算结果主表';
COMMENT ON COLUMN performance_records.kpi_score_detail IS 'JSON格式存储各指标分项得分，便于溯源';

-- 部门奖金包表
CREATE TABLE bonus_pools (
    pool_id         UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    period_id       UUID NOT NULL REFERENCES performance_periods(period_id),
    dept_id         VARCHAR(20) NOT NULL REFERENCES departments(dept_id),

    -- 奖金包金额
    total_amount    DECIMAL(15,2) NOT NULL,             -- 部门奖金包总额
    allocated_amount DECIMAL(15,2) DEFAULT 0,           -- 已分配金额
    retained_amount DECIMAL(15,2) DEFAULT 0,            -- 留存调节池

    -- 奖金包来源说明
    calculation_basis TEXT,                             -- 计算依据说明
    approved_by     VARCHAR(20),                        -- 审批人
    approved_at     TIMESTAMPTZ,

    status          VARCHAR(20) DEFAULT 'draft',        -- draft/approved/distributed
    created_at      TIMESTAMPTZ DEFAULT NOW(),
    updated_at      TIMESTAMPTZ DEFAULT NOW(),
    CONSTRAINT uq_bonus_pool UNIQUE (period_id, dept_id)
);

COMMENT ON TABLE bonus_pools IS '部门奖金包管理表';

-- =============================================================
-- 5. 审批和审计表
-- =============================================================

-- 考核审批流程表
CREATE TABLE approval_workflows (
    approval_id     UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    period_id       UUID NOT NULL REFERENCES performance_periods(period_id),
    dept_id         VARCHAR(20) REFERENCES departments(dept_id),
    approval_type   VARCHAR(50) NOT NULL,               -- grade_distribution/bonus_pool/final_result
    submitted_by    VARCHAR(20) NOT NULL,
    submitted_at    TIMESTAMPTZ DEFAULT NOW(),

    current_step    INTEGER DEFAULT 1,
    total_steps     INTEGER DEFAULT 2,

    -- 审批内容快照（JSON）
    submission_data JSONB,

    status          VARCHAR(20) DEFAULT 'pending',      -- pending/approved/rejected/withdrawn
    final_action_by VARCHAR(20),
    final_action_at TIMESTAMPTZ,
    rejection_reason TEXT,

    wecom_task_id   VARCHAR(100),                       -- 企业微信审批单 ID
    created_at      TIMESTAMPTZ DEFAULT NOW()
);

-- 操作审计日志
CREATE TABLE audit_logs (
    log_id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    table_name      VARCHAR(50) NOT NULL,
    record_id       VARCHAR(100) NOT NULL,
    action          VARCHAR(20) NOT NULL,               -- INSERT/UPDATE/DELETE
    old_values      JSONB,
    new_values      JSONB,
    performed_by    VARCHAR(50) NOT NULL,               -- 操作人（可以是 agent/hr_id/system）
    ip_address      INET,
    created_at      TIMESTAMPTZ DEFAULT NOW()
);

COMMENT ON TABLE audit_logs IS '全量操作审计日志，不可删除';

-- =============================================================
-- 6. 通知记录表
-- =============================================================

CREATE TABLE notification_logs (
    notif_id        UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    period_id       UUID REFERENCES performance_periods(period_id),
    employee_id     VARCHAR(20) REFERENCES employees(employee_id),
    notif_type      VARCHAR(50) NOT NULL,               -- result_notice/reminder/report
    channel         VARCHAR(20) NOT NULL,               -- wecom/email/app
    recipient       VARCHAR(100) NOT NULL,              -- 接收方（userid 或 email）
    message_preview TEXT,                               -- 消息摘要
    wecom_msgid     VARCHAR(100),                       -- 企业微信消息 ID
    status          VARCHAR(20) DEFAULT 'pending',      -- pending/sent/failed
    sent_at         TIMESTAMPTZ,
    error_message   TEXT,
    created_at      TIMESTAMPTZ DEFAULT NOW()
);

COMMENT ON TABLE notification_logs IS '通知发送记录，用于追踪推送状态';

-- =============================================================
-- 7. 系统配置表
-- =============================================================

CREATE TABLE system_configs (
    config_key      VARCHAR(100) PRIMARY KEY,
    config_value    TEXT NOT NULL,
    config_type     VARCHAR(20) DEFAULT 'string',       -- string/json/number/boolean
    description     TEXT,
    updated_by      VARCHAR(50),
    updated_at      TIMESTAMPTZ DEFAULT NOW()
);

COMMENT ON TABLE system_configs IS '系统全局配置键值表';

-- 初始化系统配置
INSERT INTO system_configs (config_key, config_value, config_type, description) VALUES
('default_forced_dist_S',   '0.10', 'number', '强制分布 S 级上限比例'),
('default_forced_dist_A',   '0.20', 'number', '强制分布 A 级上限比例'),
('default_forced_dist_B',   '0.50', 'number', '强制分布 B 级目标比例'),
('default_forced_dist_C',   '0.15', 'number', '强制分布 C 级上限比例'),
('default_forced_dist_D',   '0.05', 'number', '强制分布 D 级上限比例'),
('bonus_multiplier_S',      '1.5',  'number', '奖金系数：S级'),
('bonus_multiplier_A',      '1.2',  'number', '奖金系数：A级'),
('bonus_multiplier_B',      '1.0',  'number', '奖金系数：B级'),
('bonus_multiplier_C',      '0.7',  'number', '奖金系数：C级'),
('bonus_multiplier_D',      '0.0',  'number', '奖金系数：D级'),
('new_employee_min_days',   '60',   'number', '新员工豁免绩效考核最低在职天数'),
('wecom_notification_enabled', 'true', 'boolean', '是否启用企业微信推送'),
('erp_sync_interval_hours', '24',   'number', '从ERP同步员工数据的间隔小时数');

-- =============================================================
-- 8. 索引优化
-- =============================================================

CREATE INDEX idx_employees_dept ON employees(dept_id);
CREATE INDEX idx_employees_wecom ON employees(wecom_userid);
CREATE INDEX idx_employees_erp ON employees(erp_employee_id);
CREATE INDEX idx_employees_active ON employees(is_active, termination_date);

CREATE INDEX idx_kpi_raw_period_emp ON kpi_raw_data(period_id, employee_id);
CREATE INDEX idx_kpi_raw_metric ON kpi_raw_data(metric_id);

CREATE INDEX idx_perf_records_period ON performance_records(period_id);
CREATE INDEX idx_perf_records_dept ON performance_records(dept_id);
CREATE INDEX idx_perf_records_status ON performance_records(status);
CREATE INDEX idx_perf_records_grade ON performance_records(period_id, grade_code);

CREATE INDEX idx_bonus_pools_period ON bonus_pools(period_id);

CREATE INDEX idx_notif_logs_employee ON notification_logs(employee_id, period_id);
CREATE INDEX idx_notif_logs_status ON notification_logs(status, channel);

CREATE INDEX idx_audit_table_record ON audit_logs(table_name, record_id);
CREATE INDEX idx_audit_created ON audit_logs(created_at DESC);

-- =============================================================
-- 9. 视图
-- =============================================================

-- 当期绩效汇总视图（供 HR 查看）
CREATE VIEW v_current_performance_summary AS
SELECT
    pp.period_name,
    d.dept_name,
    e.name AS employee_name,
    e.job_level,
    pr.kpi_score,
    pr.grade_code,
    pr.grade_name,
    pr.bonus_allocated,
    pr.proration_ratio,
    pr.status,
    pr.grade_adjusted
FROM performance_records pr
JOIN performance_periods pp ON pr.period_id = pp.period_id
JOIN employees e ON pr.employee_id = e.employee_id
JOIN departments d ON pr.dept_id = d.dept_id
WHERE pp.status NOT IN ('draft')
ORDER BY d.dept_name, pr.grade_code, pr.kpi_score DESC;

-- 部门绩效等级分布视图
CREATE VIEW v_dept_grade_distribution AS
SELECT
    pp.period_name,
    pp.year,
    pp.quarter,
    d.dept_id,
    d.dept_name,
    pr.grade_code,
    COUNT(*) AS employee_count,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (
        PARTITION BY pp.period_id, d.dept_id
    ), 2) AS percentage
FROM performance_records pr
JOIN performance_periods pp ON pr.period_id = pp.period_id
JOIN departments d ON pr.dept_id = d.dept_id
WHERE pr.status IN ('confirmed', 'notified')
GROUP BY pp.period_id, pp.period_name, pp.year, pp.quarter,
         d.dept_id, d.dept_name, pr.grade_code
ORDER BY pp.year DESC, pp.quarter DESC, d.dept_name, pr.grade_code;

-- 员工绩效历史视图（供员工自助查询）
CREATE VIEW v_employee_performance_history AS
SELECT
    e.employee_id,
    e.name AS employee_name,
    pp.period_name,
    pp.year,
    pp.quarter,
    pr.kpi_score,
    pr.grade_code,
    pr.grade_name,
    pr.bonus_allocated,
    pr.notified_at
FROM performance_records pr
JOIN performance_periods pp ON pr.period_id = pp.period_id
JOIN employees e ON pr.employee_id = e.employee_id
WHERE pr.status = 'notified'
ORDER BY e.employee_id, pp.year DESC, pp.quarter DESC;

-- =============================================================
-- 10. 触发器：自动更新 updated_at
-- =============================================================

CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_employees_updated_at
    BEFORE UPDATE ON employees
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

CREATE TRIGGER trg_performance_records_updated_at
    BEFORE UPDATE ON performance_records
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

CREATE TRIGGER trg_bonus_pools_updated_at
    BEFORE UPDATE ON bonus_pools
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

CREATE TRIGGER trg_kpi_raw_data_updated_at
    BEFORE UPDATE ON kpi_raw_data
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();
