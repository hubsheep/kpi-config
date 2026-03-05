# 人人账本 · 绩效考核 AI Agent 系统

基于「人人账本」理念，让每位员工的绩效账本透明、可追溯、公正分配。

**技术栈：** Dify + Claude claude-sonnet-4-6 + n8n + 企业微信 + 用友/金蝶 + PostgreSQL

---

## 快速开始

### 第一步：配置环境变量

```bash
cp .env.example .env
# 编辑 .env，填写数据库、API 密钥等配置
```

### 第二步：安装 Python 依赖

```bash
pip install -r requirements.txt
```

### 第三步：初始化数据库

```bash
psql -U postgres -d performance_db -f database/schema.sql
```

### 第四步：生成 Word/Excel 模板文件

```bash
python templates/generate_templates.py
```

执行后在 `templates/` 目录生成：
- `performance_report_template.docx` — 部门绩效报告模板
- `employee_notice_template.docx` — 员工通知函模板
- `salary_calculation.xlsx` — 薪酬核算表（含公式）

### 第五步：导入 Dify Agent 配置

1. 登录 Dify 管理界面
2. 「应用」→「从 DSL 文件创建」→ 上传 `workflows/dify_agent_config.yaml`
3. 在应用设置中填写 Anthropic API Key

### 第六步：导入 n8n 工作流

1. 登录 n8n 管理界面
2. 「Workflows」→「Import from File」，分别导入：
   - `workflows/n8n_quarterly_trigger.json` — 季度自动触发
   - `workflows/n8n_employee_query.json` — 员工微信查询

---

## 项目结构

```
G:\TreaWorkspace\
├── agent/
│   └── performance_advisor_prompt.md    # 绩效顾问 Agent 角色设定（人人账本理念）
│
├── mcp-config/
│   └── mcp_servers.json                 # MCP 工具服务器配置
│
├── api-connectors/
│   ├── yonyou_api.py                    # 用友 YonBIP API 连接器
│   ├── kingdee_api.py                   # 金蝶云星空 API 连接器
│   └── wecom_api.py                     # 企业微信 OpenAPI 封装
│
├── workflows/
│   ├── n8n_quarterly_trigger.json       # n8n 季度考核自动触发流程
│   ├── n8n_employee_query.json          # n8n 员工微信查询处理流程
│   └── dify_agent_config.yaml           # Dify Agent 配置（导入 DSL）
│
├── templates/
│   ├── generate_templates.py            # 模板生成脚本（运行后生成下方文件）
│   ├── performance_report_template.docx # 部门绩效报告 Word 模板（生成后）
│   ├── employee_notice_template.docx    # 员工通知函 Word 模板（生成后）
│   └── salary_calculation.xlsx          # 薪酬核算 Excel 模板（生成后）
│
├── database/
│   └── schema.sql                       # PostgreSQL 完整数据库 Schema
│
├── data/
│   └── excel/                           # 部门上报 KPI 数据 Excel 存放目录
│
├── output/
│   ├── reports/                         # 生成的 PDF 报告输出目录
│   └── notices/                         # 生成的员工通知函输出目录
│
├── .env.example                         # 环境变量模板（复制为 .env 后填写）
├── requirements.txt                     # Python 依赖清单
└── README.md                            # 本文件
```

---

## 三类用户使用方式

### HR 管理员

通过 Dify 对话界面操作，输入指令即可驱动完整考核流程：

```
"请为销售部做2024Q3绩效考核"
"核算研发部奖金包，总额80万"
"生成所有部门Q3绩效汇总报告，推送给管理层"
```

### 员工自助查询

在企业微信中发消息给绩效 Bot：

```
"查询我的Q3绩效"
"查询我的奖金"
"查询历史绩效"
```

### 管理层

- 通过企业微信接收季度绩效报告推送（PDF 附件）
- 通过企业微信审批应用完成薪酬方案审批

---

## API 接入说明

### 用友 YonBIP

```python
from api_connectors.yonyou_api import YonyouClient

client = YonyouClient()
# 获取销售部所有员工
employees = client.get_all_active_employees(dept_id="SALES_DEPT")
```

### 金蝶云星空

```python
from api_connectors.kingdee_api import KingdeeClient

client = KingdeeClient()
employees = client.get_active_employees(dept_number="1001")
```

### 企业微信推送

```python
from api_connectors.wecom_api import WecomClient

wc = WecomClient()
# 发送绩效结果通知
wc.notify_performance_result(
    user_id="zhangsan",
    employee_name="张三",
    period_name="2024Q3",
    grade="A",
    kpi_score=108.5,
    bonus_amount=12000,
)
```

---

## 数据库主要表说明

| 表名 | 说明 |
|------|------|
| `employees` | 员工基本信息（从 ERP 同步） |
| `departments` | 部门信息 |
| `performance_periods` | 考核周期定义 |
| `kpi_metrics` | KPI 指标定义 |
| `kpi_raw_data` | 员工 KPI 原始数据 |
| `performance_records` | 绩效计算结果主表 |
| `bonus_pools` | 部门奖金包 |
| `audit_logs` | 操作审计日志（不可删除） |
| `notification_logs` | 通知推送记录 |

---

## 实施路线图

| 阶段 | 周期 | 目标 |
|------|------|------|
| **第一阶段** | 第1-2周 | Dify Agent 上线，手动数据测试计算逻辑 |
| **第二阶段** | 第3-4周 | 对接用友/金蝶 + Excel MCP + 报告生成 |
| **第三阶段** | 第5-6周 | n8n 定时触发 + 企业微信全场景上线 |

---

## 安全注意事项

- `.env` 文件**绝不**提交到版本控制系统
- 薪资字段（`base_salary_monthly`, `bonus_allocated`）在日志中自动脱敏
- 员工只能查询自己的绩效记录（通过企业微信 UserID 鉴权）
- 所有写库操作须经 HR 确认后执行，Agent 不自动推送未确认数据
- 审计日志表不提供删除接口，完整保留所有操作记录
