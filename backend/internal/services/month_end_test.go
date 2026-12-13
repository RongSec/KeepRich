package services

import (
	"testing"
	"time"

	"github.com/yourname/family-finance/backend/internal/models"
)

// 月末自动补存：按 储蓄→投资→应急→养老 顺序补足本月差额，且同月只补一次。
func TestRunMonthEndAllocation(t *testing.T) {
	db := ledgerTestDB(t)
	if err := db.AutoMigrate(&models.Family{}); err != nil {
		t.Fatalf("migrate family: %v", err)
	}
	now := time.Now()
	lastDay := time.Date(now.Year(), now.Month(), 1, 12, 0, 0, 0, now.Location()).
		AddDate(0, 1, -1)
	monthStart := time.Date(now.Year(), now.Month(), 1, 1, 0, 0, 0, now.Location())

	u := models.User{Username: "m7", PasswordHash: "x"}
	if err := db.Create(&u).Error; err != nil {
		t.Fatalf("user: %v", err)
	}
	uid := u.ID
	// 工资 10000，按默认比例分配
	if err := db.Create(&models.Transaction{
		UID: uid, Scope: models.TxScopePersonal, Type: models.TxTypeIncome,
		Category: models.IncomeSalary, Amount: 10000, OccurredAt: monthStart.Unix(),
	}).Error; err != nil {
		t.Fatalf("salary: %v", err)
	}

	res, err := RunMonthEndAllocation(db, lastDay)
	if err != nil {
		t.Fatalf("run: %v", err)
	}
	if len(res) == 0 {
		t.Fatalf("最后一天应产生补存，实际 0 条")
	}
	if !IsLastDayOfMonth(lastDay) {
		t.Fatalf("最后一天判定失败：%v", lastDay)
	}

	var saving float64
	db.Model(&models.Transaction{}).
		Where("uid = ? AND category = ?", uid, models.TransferToSaving).
		Select("COALESCE(SUM(amount),0)").Scan(&saving)
	if saving <= 0 {
		t.Fatalf("储蓄桶应被补存，实际 %.2f", saving)
	}

	// 幂等：同一天再跑一次不应重复入账
	var before int64
	db.Model(&models.Transaction{}).Where("uid = ?", uid).Count(&before)
	if _, err := RunMonthEndAllocation(db, lastDay); err != nil {
		t.Fatalf("second run: %v", err)
	}
	var after int64
	db.Model(&models.Transaction{}).Where("uid = ?", uid).Count(&after)
	if after != before {
		t.Fatalf("重复运行产生了新账单：%d → %d", before, after)
	}
}

// 非最后一天不应补存
func TestMonthEndAllocationSkipsNonLastDay(t *testing.T) {
	db := ledgerTestDB(t)
	mid := time.Date(2026, 3, 15, 12, 0, 0, 0, time.Local)
	res, err := RunMonthEndAllocation(db, mid)
	if err != nil {
		t.Fatalf("run: %v", err)
	}
	if len(res) != 0 {
		t.Fatalf("月中不应补存，实际 %d 条", len(res))
	}
}
