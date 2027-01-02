package services

import (
	"math"
	"testing"
	"time"

	"github.com/glebarez/sqlite"
	"github.com/yourname/family-finance/backend/config"
	"github.com/yourname/family-finance/backend/internal/models"
	"github.com/yourname/family-finance/backend/internal/utils"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

// 消费额度桶（consumption）按月推演测试。
// 固定 now 做推演，避免用例随真实日期漂移；覆盖：
// 自动入账=工资×比例 / 50/50 结转 / 超支 50% 负结转 + 未分配桶负债 / 跨月推演（含多来源支出）。

func ledgerTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	dsn := "file:ledger_" + t.Name() + "?mode=memory&cache=shared"
	db, err := gorm.Open(sqlite.Open(dsn), &gorm.Config{
		Logger: logger.Default.LogMode(logger.Silent),
	})
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	if sqlDB, err := db.DB(); err == nil {
		sqlDB.SetMaxOpenConns(1)
	}
	if err := db.AutoMigrate(
		&models.User{}, &models.Transaction{}, &models.FinancialPlan{}, &models.FamilyMember{},
		&models.PurchasePlan{}, &models.InvestmentRecord{}, &models.FutureBenefit{},
		&models.HousingFundLoan{}, &models.CommercialLoan{}, &models.BorrowedMoney{},
		&models.Notification{},
	); err != nil {
		t.Fatalf("migrate: %v", err)
	}
	if config.C == nil {
		config.C = &config.Config{}
	}
	return db
}

func ledgerInsertTx(t *testing.T, db *gorm.DB, uid uint64, typ, category string, amount float64, at time.Time, sourceBucket, sourceDetails string) {
	t.Helper()
	tx := models.Transaction{
		UID:           uid,
		Scope:         models.TxScopePersonal,
		Type:          typ,
		Category:      category,
		Amount:        amount,
		OccurredAt:    at.Unix(),
		SourceBucket:  sourceBucket,
		SourceDetails: sourceDetails,
	}
	if err := db.Create(&tx).Error; err != nil {
		t.Fatalf("插入流水失败: %v", err)
	}
}

func ledgerInsertPlan(t *testing.T, db *gorm.DB, uid uint64, consumptionRatio float64) {
	t.Helper()
	p := models.FinancialPlan{
		Scope:            models.TxScopePersonal,
		UID:              uid,
		TargetID:         uid,
		LoanRatio:        0.25,
		SavingRatio:      0.2,
		InvestmentRatio:  0.2,
		EmergencyRatio:   0.1,
		PensionRatio:     0.1,
		ConsumptionRatio: consumptionRatio,
	}
	if err := db.Create(&p).Error; err != nil {
		t.Fatalf("插入规划失败: %v", err)
	}
}

// TestConsumptionAutoInFromSalary 消费桶自动入账 = 工资 × 消费比例
func TestConsumptionAutoInFromSalary(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	now := time.Date(2026, 3, 15, 12, 0, 0, 0, time.Local)
	ledgerInsertPlan(t, db, uid, 0.25)
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 3, 5, 10, 0, 0, 0, time.Local), "", "")

	led := NewFinanceService(db).consumptionLedger(models.TxScopePersonal, uid, nil, now, 0.25)
	if led.AutoIn != 2500 {
		t.Fatalf("自动入账 = %.2f，期望 2500.00（10000 × 0.25）", led.AutoIn)
	}
	if led.Balance != 2500 {
		t.Fatalf("当前余额 = %.2f，期望 2500.00", led.Balance)
	}
	if led.CarryIn != 0 || led.Spend != 0 || led.RefundSum != 0 {
		t.Fatalf("首月应无结转/支出/回流：carryIn=%.2f spend=%.2f refund=%.2f",
			led.CarryIn, led.Spend, led.RefundSum)
	}
	if led.AutoInSum != 2500 {
		t.Fatalf("自动入账累计 = %.2f，期望 2500.00", led.AutoInSum)
	}
}

// TestConsumptionCarryOverSplitHalf 月末余额>0：carryIn 与 refund 各一半
func TestConsumptionCarryOverSplitHalf(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	now := time.Date(2026, 3, 15, 12, 0, 0, 0, time.Local)
	ledgerInsertPlan(t, db, uid, 0.25)
	// 上月（2026-02）：工资 10000 → 自动入账 2500，消费桶支出 500，剩余 2000
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 2, 10, 10, 0, 0, 0, time.Local), "", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseDaily, 500,
		time.Date(2026, 2, 12, 10, 0, 0, 0, time.Local), "consumption", "")

	led := NewFinanceService(db).consumptionLedger(models.TxScopePersonal, uid, nil, now, 0.25)
	if led.CarryIn != 1000 {
		t.Fatalf("本月结转入 = %.2f，期望 1000.00（2000 × 0.5）", led.CarryIn)
	}
	if led.RefundSum != 1000 {
		t.Fatalf("结转回流累计 = %.2f，期望 1000.00（2000 × 0.5）", led.RefundSum)
	}
	if led.Balance != 1000 {
		t.Fatalf("当前余额 = %.2f，期望 1000.00", led.Balance)
	}
	if led.AutoIn != 0 || led.Spend != 0 {
		t.Fatalf("本月应无自动入账/支出：autoIn=%.2f spend=%.2f", led.AutoIn, led.Spend)
	}
}

// TestConsumptionOverspendHalfCarry 月末余额<0：超支也只结转 50% 负数，不产生回流
func TestConsumptionOverspendHalfCarry(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	now := time.Date(2026, 3, 15, 12, 0, 0, 0, time.Local)
	ledgerInsertPlan(t, db, uid, 0.25)
	// 上月（2026-02）：自动入账 2500，支出 3200（服务层不拦超额，直接构造超支态）
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 2, 10, 10, 0, 0, 0, time.Local), "", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseDaily, 3200,
		time.Date(2026, 2, 12, 10, 0, 0, 0, time.Local), "consumption", "")

	led := NewFinanceService(db).consumptionLedger(models.TxScopePersonal, uid, nil, now, 0.25)
	if led.CarryIn != -350 {
		t.Fatalf("本月结转入 = %.2f，期望 -350.00（超支 -700 只扣 50%%）", led.CarryIn)
	}
	if led.RefundSum != 0 {
		t.Fatalf("结转回流累计 = %.2f，期望 0（超支不回流）", led.RefundSum)
	}
	if led.Balance != -350 {
		t.Fatalf("当前余额 = %.2f，期望 -350.00", led.Balance)
	}
	// 消费桶负债：上月超支 -700，其中 50%（-350）已结转入本月，剩 -350 未分配
	if led.OverspendTotal != -700 {
		t.Fatalf("上月超支总额 = %.2f，期望 -700.00", led.OverspendTotal)
	}
	if led.DebtPending != -350 {
		t.Fatalf("未分配桶负债 = %.2f，期望 -350.00", led.DebtPending)
	}
}

// TestConsumptionDebtFieldsZeroWhenNoOverspend 上月无超支（结余/持平）时桶负债为 0
func TestConsumptionDebtFieldsZeroWhenNoOverspend(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	now := time.Date(2026, 3, 15, 12, 0, 0, 0, time.Local)
	ledgerInsertPlan(t, db, uid, 0.25)
	// 2 月：自动 2500，支出 1000 → 月末结余 1500（不超支）
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 2, 10, 10, 0, 0, 0, time.Local), "", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseDaily, 1000,
		time.Date(2026, 2, 12, 10, 0, 0, 0, time.Local), "consumption", "")

	led := NewFinanceService(db).consumptionLedger(models.TxScopePersonal, uid, nil, now, 0.25)
	if led.OverspendTotal != 0 || led.DebtPending != 0 {
		t.Fatalf("上月结余时桶负债应为 0，实际 overspend=%.2f debt=%.2f", led.OverspendTotal, led.DebtPending)
	}
}

// TestConsumptionDebtCentsSplit 奇数分超支：50% 结转按分截断，未分配部分补齐到分
func TestConsumptionDebtCentsSplit(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	now := time.Date(2026, 3, 15, 12, 0, 0, 0, time.Local)
	ledgerInsertPlan(t, db, uid, 0.25)
	// 2 月：自动入账 2500，支出 2600.23 → 超支 -100.23
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 2, 10, 10, 0, 0, 0, time.Local), "", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseDaily, 2600.23,
		time.Date(2026, 2, 12, 10, 0, 0, 0, time.Local), "consumption", "")

	led := NewFinanceService(db).consumptionLedger(models.TxScopePersonal, uid, nil, now, 0.25)
	if led.OverspendTotal != -100.23 {
		t.Fatalf("上月超支总额 = %.2f，期望 -100.23", led.OverspendTotal)
	}
	if led.CarryIn != -50.11 {
		t.Fatalf("本月结转入 = %.2f，期望 -50.11（-10023 分整除向零截断）", led.CarryIn)
	}
	if led.DebtPending != -50.12 {
		t.Fatalf("未分配桶负债 = %.2f，期望 -50.12（补齐奇数分）", led.DebtPending)
	}
	if math.Abs((led.CarryIn+led.DebtPending)-led.OverspendTotal) > 1e-9 {
		t.Fatalf("结转入 + 未分配 = %.2f，应与超支总额 %.2f 相等", led.CarryIn+led.DebtPending, led.OverspendTotal)
	}
}

// TestConsumptionDebtBucketJoinsNextMonthSplit 消费负债桶参与下月月初结算：
// 月末把「当月余额 + 消费负债桶」合并后对半分，未分配的一半不会消失。
func TestConsumptionDebtBucketJoinsNextMonthSplit(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	now := time.Date(2026, 4, 15, 12, 0, 0, 0, time.Local)
	ledgerInsertPlan(t, db, uid, 0.25)
	// 2026-01：自动入账 2500，支出 3200 → 月末超支 -700
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 1, 10, 10, 0, 0, 0, time.Local), "", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseDaily, 3200,
		time.Date(2026, 1, 12, 10, 0, 0, 0, time.Local), "consumption", "")
	// 2026-02 月初：结转入 -350、负债桶 -350；2 月无收支 → 月末余额 -350
	// 2026-02 月末：-350 + (-350) = -700 → 3 月结转入 -350、负债桶 -350
	// 2026-03 同样无收支 → 4 月月初仍是结转入 -350、负债桶 -350（旧逻辑会衰减成 -175）
	led := NewFinanceService(db).consumptionLedger(models.TxScopePersonal, uid, nil, now, 0.25)
	if led.CarryIn != -350 {
		t.Fatalf("本月结转入 = %.2f，期望 -350.00（余额与负债桶合并后对半）", led.CarryIn)
	}
	if led.Balance != -350 {
		t.Fatalf("当前余额 = %.2f，期望 -350.00", led.Balance)
	}
	if led.OverspendTotal != -700 {
		t.Fatalf("月初累计欠债 = %.2f，期望 -700.00", led.OverspendTotal)
	}
	if led.DebtPending != -350 {
		t.Fatalf("消费负债桶 = %.2f，期望 -350.00", led.DebtPending)
	}
	if led.RefundSum != 0 {
		t.Fatalf("结转回流累计 = %.2f，期望 0（欠债月份不回流）", led.RefundSum)
	}
}

// TestConsumptionDebtBucketClearedBySurplus 余额与负债桶合并后转正：
// 对半分，一半结转入下月、一半回流待支配，负债桶清零。
func TestConsumptionDebtBucketClearedBySurplus(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	now := time.Date(2026, 3, 15, 12, 0, 0, 0, time.Local)
	ledgerInsertPlan(t, db, uid, 0.25)
	// 2026-01：超支 -700 → 2 月结转入 -350、负债桶 -350
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 1, 10, 10, 0, 0, 0, time.Local), "", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseDaily, 3200,
		time.Date(2026, 1, 12, 10, 0, 0, 0, time.Local), "consumption", "")
	// 2026-02：工资 10000 → 自动入账 2500，无支出 → 月末余额 = 2500 - 350 = 2150
	// 合并负债桶：2150 + (-350) = 1800 → 3 月结转入 900、回流 900、负债桶清零
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 2, 10, 10, 0, 0, 0, time.Local), "", "")

	led := NewFinanceService(db).consumptionLedger(models.TxScopePersonal, uid, nil, now, 0.25)
	if led.CarryIn != 900 {
		t.Fatalf("本月结转入 = %.2f，期望 900.00（(2150 − 350) × 0.5）", led.CarryIn)
	}
	if led.Balance != 900 {
		t.Fatalf("当前余额 = %.2f，期望 900.00", led.Balance)
	}
	if led.RefundSum != 900 {
		t.Fatalf("结转回流累计 = %.2f，期望 900.00", led.RefundSum)
	}
	if led.OverspendTotal != 0 || led.DebtPending != 0 {
		t.Fatalf("负债清零后两个负债字段应为 0，实际 overspend=%.2f debt=%.2f", led.OverspendTotal, led.DebtPending)
	}
}

// TestConsumptionCrossMonthDerivation 跨月推演（两个月连续）+ 多来源支出归月
func TestConsumptionCrossMonthDerivation(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	now := time.Date(2026, 3, 15, 12, 0, 0, 0, time.Local)
	ledgerInsertPlan(t, db, uid, 0.25)

	// 2026-01：工资 10000 → 自动入账 2500，无支出 → 月末 carry 1250 / refund 1250
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 1, 5, 10, 0, 0, 0, time.Local), "", "")
	// 2026-02：工资 10000 → 自动入账 2500；支出 700（单来源 200 + 多来源里 consumption 500）
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000,
		time.Date(2026, 2, 5, 10, 0, 0, 0, time.Local), "", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseDaily, 200,
		time.Date(2026, 2, 8, 10, 0, 0, 0, time.Local), "consumption", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseBigPurchase, 700,
		time.Date(2026, 2, 9, 10, 0, 0, 0, time.Local), "",
		`[{"bucket":"cash","amount":200},{"bucket":"consumption","amount":500}]`)

	led := NewFinanceService(db).consumptionLedger(models.TxScopePersonal, uid, nil, now, 0.25)
	// 2026-02 结算：bal = 2500 + 1250 − 700 = 3050 → carry 1525 / refund 1525
	if led.CarryIn != 1525 {
		t.Fatalf("本月结转入 = %.2f，期望 1525.00", led.CarryIn)
	}
	if led.RefundSum != 2775 {
		t.Fatalf("结转回流累计 = %.2f，期望 2775.00（1250 + 1525）", led.RefundSum)
	}
	if led.Balance != 1525 {
		t.Fatalf("当前余额 = %.2f，期望 1525.00", led.Balance)
	}
	if led.AutoInSum != 5000 {
		t.Fatalf("自动入账累计 = %.2f，期望 5000.00（1、2 月各 2500）", led.AutoInSum)
	}
	// 2 月消费桶支出应为 200 + 500 = 700（cash 部分不计）
	if led.Spend != 0 {
		t.Fatalf("本月支出 = %.2f，期望 0（当前月无支出）", led.Spend)
	}
}

// TestOverviewConsumptionFieldsAndGetOverview 口径联调：
// MonthConsumableLeft = consumptionBalance；RemainingBudget = 现金池 − 自动入账累计 + 回流累计；
// 构成明细恒等式 CashPoolIncome − CashPoolTransfer − CashPoolExpense ≡ RemainingBudget。
func TestOverviewConsumptionFieldsAndGetOverview(t *testing.T) {
	db := ledgerTestDB(t)
	const uid = uint64(1)
	ledgerInsertPlan(t, db, uid, 0.25)
	// 本月工资 10000，消费桶支出 300
	ledgerInsertTx(t, db, uid, models.TxTypeIncome, models.IncomeSalary, 10000, time.Now(), "", "")
	ledgerInsertTx(t, db, uid, models.TxTypeExpense, models.ExpenseDaily, 300, time.Now(), "consumption", "")

	ov, err := NewFinanceService(db).GetOverview(models.TxScopePersonal, uid, nil)
	if err != nil {
		t.Fatalf("GetOverview 失败: %v", err)
	}
	if ov.ConsumptionAutoIn != 2500 {
		t.Fatalf("consumptionAutoIn = %.2f，期望 2500.00", ov.ConsumptionAutoIn)
	}
	if ov.ConsumptionSpend != 300 {
		t.Fatalf("consumptionSpend = %.2f，期望 300.00", ov.ConsumptionSpend)
	}
	if ov.ConsumptionCarryIn != 0 {
		t.Fatalf("consumptionCarryIn = %.2f，期望 0", ov.ConsumptionCarryIn)
	}
	if ov.ConsumptionBalance != 2200 {
		t.Fatalf("consumptionBalance = %.2f，期望 2200.00", ov.ConsumptionBalance)
	}
	if ov.MonthConsumableLeft != ov.ConsumptionBalance {
		t.Fatalf("monthConsumableLeft = %.2f，应等于 consumptionBalance = %.2f",
			ov.MonthConsumableLeft, ov.ConsumptionBalance)
	}
	// 剩余待支配 = 纯现金池 = 工资 10000（额度与额度桶消费都不扣待支配）
	if ov.RemainingBudget != 10000 {
		t.Fatalf("remainingBudget = %.2f，期望 10000.00（额度及额度桶消费不扣待支配）", ov.RemainingBudget)
	}
	// 构成明细恒等式（供「剩余待支配」弹窗自洽）
	balance := ov.CashPoolIncome - ov.CashPoolTransfer - ov.CashPoolExpense
	if utils.Round2(balance) != ov.RemainingBudget {
		t.Fatalf("构成明细不自洽：%.2f − %.2f − %.2f = %.2f ≠ remainingBudget %.2f",
			ov.CashPoolIncome, ov.CashPoolTransfer, ov.CashPoolExpense, balance, ov.RemainingBudget)
	}
}
