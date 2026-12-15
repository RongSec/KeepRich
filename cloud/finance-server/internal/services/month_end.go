package services

import (
	"fmt"
	"time"

	"github.com/yourname/family-finance/backend/internal/models"
	"github.com/yourname/family-finance/backend/internal/utils"
	"gorm.io/gorm"
)

// MonthEndNotePrefix 自动补存的备注前缀；用于幂等判定（同月同桶只补一次）
const MonthEndNotePrefix = "月末自动补存"

// MonthEndResult 一条补存记录（用于日志）
type MonthEndResult struct {
	Scope  string
	Bucket string
	Amount float64
}

// 补存顺序：先保底（储蓄），再增值（投资），再安全垫（应急），最后长期（养老）
var monthEndOrder = []struct {
	Category string
	Bucket   string
	Target   func(a *Allocation) float64
	Done     func(a *Allocation) float64
}{
	{models.TransferToSaving, "saving",
		func(a *Allocation) float64 { return a.SavingTarget },
		func(a *Allocation) float64 { return a.SavingThisMonth }},
	{models.TransferToInvestment, "investment",
		func(a *Allocation) float64 { return a.InvestmentTarget },
		func(a *Allocation) float64 { return a.InvestmentThisMonth }},
	{models.TransferToEmergency, "emergency",
		func(a *Allocation) float64 { return a.EmergencyTarget },
		func(a *Allocation) float64 { return a.EmergencyThisMonth }},
	{models.TransferToPension, "pension",
		func(a *Allocation) float64 { return a.PensionTarget },
		func(a *Allocation) float64 { return a.PensionThisMonth }},
}

// IsLastDayOfMonth 今天是不是本月最后一天
func IsLastDayOfMonth(t time.Time) bool {
	return t.AddDate(0, 0, 1).Day() == 1
}

// RunMonthEndAllocation 在每月最后一天，检查各桶「本月还差多少」，
// 按顺序从待支配里自动补存。待支配不足时按顺序用尽为止。
//
// 幂等：同一 scope + 同一个桶 + 同一个月的自动补存只做一次（按备注判定）。
func RunMonthEndAllocation(db *gorm.DB, now time.Time) ([]MonthEndResult, error) {
	if !IsLastDayOfMonth(now) {
		return nil, nil
	}
	monthKey := now.Format("2006-01")
	note := fmt.Sprintf("%s %s", MonthEndNotePrefix, monthKey)

	var out []MonthEndResult
	svc := NewFinanceService(db)

	type target struct {
		scope    string
		uid      uint64
		familyID *uint64
	}
	var targets []target

	// 个人：只对当月有工资收入的用户补存（没收入就没有应存额）
	var uids []uint64
	if err := db.Model(&models.Transaction{}).
		Where("type = ? AND category = ? AND occurred_at >= ?",
			models.TxTypeIncome, models.IncomeSalary, monthStartUnix(now)).
		Distinct("uid").Pluck("uid", &uids).Error; err != nil {
		return nil, err
	}
	for _, u := range uids {
		targets = append(targets, target{scope: models.TxScopePersonal, uid: u})
	}
	// 家庭：按家庭汇总
	var fams []models.Family
	if err := db.Find(&fams).Error; err != nil {
		return nil, err
	}
	for i := range fams {
		fid := fams[i].ID
		admin := fams[i].AdminID
		targets = append(targets, target{scope: models.TxScopeFamily, uid: admin, familyID: &fid})
	}

	for _, t := range targets {
		ov, err := svc.GetOverview(t.scope, t.uid, t.familyID)
		if err != nil || ov == nil {
			continue
		}
		cash := ov.RemainingBudget
		for _, step := range monthEndOrder {
			due := step.Target(&ov.Allocation) - step.Done(&ov.Allocation)
			if due <= 0.005 || cash <= 0.005 {
				continue
			}
			amount := due
			if amount > cash {
				amount = cash
			}
			amount = utils.Round2(amount)
			if amount <= 0.005 {
				continue
			}
			// 幂等：同月同桶已有自动补存则跳过
			var n int64
			q := db.Model(&models.Transaction{}).
				Where("scope = ? AND type = ? AND category = ? AND note = ?",
					t.scope, models.TxTypeTransfer, step.Category, note)
			if t.familyID != nil {
				q = q.Where("family_id = ?", *t.familyID)
			} else {
				q = q.Where("uid = ? AND family_id IS NULL", t.uid)
			}
			if err := q.Count(&n).Error; err == nil && n > 0 {
				cash -= amount
				continue
			}
			tx := models.Transaction{
				UID:          t.uid,
				Scope:        t.scope,
				Type:         models.TxTypeTransfer,
				Category:     step.Category,
				Amount:       amount,
				Note:         note,
				OccurredAt:   now.Unix(),
				TargetBucket: step.Bucket,
			}
			if t.familyID != nil {
				fid := *t.familyID
				tx.FamilyID = &fid
			}
			if err := db.Create(&tx).Error; err != nil {
				continue
			}
			cash -= amount
			out = append(out, MonthEndResult{Scope: t.scope, Bucket: step.Bucket, Amount: amount})
		}
	}
	return out, nil
}

func monthStartUnix(t time.Time) int64 {
	return time.Date(t.Year(), t.Month(), 1, 0, 0, 0, 0, t.Location()).Unix()
}
