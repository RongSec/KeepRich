package handlers

import (
	"fmt"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"github.com/yourname/family-finance/backend/internal/database"
	"github.com/yourname/family-finance/backend/internal/middleware"
	"github.com/yourname/family-finance/backend/internal/models"
	"github.com/yourname/family-finance/backend/internal/services"
	"github.com/yourname/family-finance/backend/internal/utils"
)

type CreatePurchaseReq struct {
	Scope      string  `json:"scope"` // personal/family
	Name       string  `json:"name"`
	Price      float64 `json:"price"`
	Priority   int     `json:"priority"`
	TargetDate int64   `json:"targetDate"`
	Note       string  `json:"note"`
}

// ListPurchasePlans 大件规划
func ListPurchasePlans(c *gin.Context) {
	uid := middleware.MustUID(c)
	scope := c.DefaultQuery("scope", models.TxScopePersonal)
	var targetID uint64
	if scope == models.TxScopePersonal {
		targetID = uid
	} else {
		var m models.FamilyMember
		if err := database.DB.Where("user_id = ? AND status = ?", uid, models.MemberStatusActive).First(&m).Error; err != nil {
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "未加入家庭")
			return
		}
		targetID = m.FamilyID
	}
	var list []models.PurchasePlan
	database.DB.Where("scope = ? AND target_id = ?", scope, targetID).Order("priority ASC, id ASC").Find(&list)
	utils.OK(c, list)
}

func CreatePurchasePlan(c *gin.Context) {
	uid := middleware.MustUID(c)
	var req CreatePurchaseReq
	if !bindJSON(c, &req) {
		return
	}
	if !requireScope(c, req.Scope) {
		return
	}
	if !requireText(c, req.Name, "名称") {
		return
	}
	if !requireAmount(c, req.Price, "价格") {
		return
	}
	var targetID uint64
	var familyID *uint64
	if req.Scope == models.TxScopePersonal {
		targetID = uid
	} else {
		var m models.FamilyMember
		if err := database.DB.Where("user_id = ? AND status = ?", uid, models.MemberStatusActive).First(&m).Error; err != nil {
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "未加入家庭")
			return
		}
		targetID = m.FamilyID
		familyID = &m.FamilyID
	}
	p := models.PurchasePlan{
		Scope:      req.Scope,
		UID:        uid,
		FamilyID:   familyID,
		TargetID:   targetID,
		Name:       req.Name,
		Price:      req.Price,
		Priority:   req.Priority,
		TargetDate: req.TargetDate,
		Note:       req.Note,
	}
	if err := database.DB.Create(&p).Error; err != nil {
		failSave(c)
		return
	}
	utils.OK(c, p)
}

func DeletePurchasePlan(c *gin.Context) {
	uid := middleware.MustUID(c)
	id := c.Param("id")
	var p models.PurchasePlan
	if err := database.DB.First(&p, id).Error; err != nil {
		utils.Fail(c, http.StatusNotFound, utils.CodeNotFound, "大件规划不存在")
		return
	}
	if p.UID != uid && middleware.MustRole(c) != "admin" {
		utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "无权删除")
		return
	}
	if err := database.DB.Delete(&p).Error; err != nil {
		failSave(c)
		return
	}
	utils.OK(c, gin.H{"ok": true})
}

type UpdatePurchaseReq struct {
	Name       *string  `json:"name"`
	Price      *float64 `json:"price"`
	Priority   *int     `json:"priority"`
	TargetDate *int64   `json:"targetDate"`
	Note       *string  `json:"note"`
}

func UpdatePurchasePlan(c *gin.Context) {
	uid := middleware.MustUID(c)
	id := c.Param("id")
	var p models.PurchasePlan
	if err := database.DB.First(&p, id).Error; err != nil {
		utils.Fail(c, http.StatusNotFound, utils.CodeNotFound, "大件规划不存在")
		return
	}
	if p.UID != uid && middleware.MustRole(c) != "admin" {
		utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "无权修改")
		return
	}
	var req UpdatePurchaseReq
	if !bindJSON(c, &req) {
		return
	}
	if req.Name != nil {
		if !requireText(c, *req.Name, "名称") {
			return
		}
		p.Name = *req.Name
	}
	if req.Price != nil {
		if !requireAmount(c, *req.Price, "价格") {
			return
		}
		p.Price = utils.Round2(*req.Price)
	}
	if req.Priority != nil {
		p.Priority = *req.Priority
	}
	if req.TargetDate != nil {
		p.TargetDate = *req.TargetDate
	}
	if req.Note != nil {
		p.Note = *req.Note
	}
	if err := database.DB.Save(&p).Error; err != nil {
		failSave(c)
		return
	}
	utils.OK(c, p)
}

type UpsertInvestmentReq struct {
	Scope   string  `json:"scope"` // personal/family
	Year    int     `json:"year"`
	Month   int     `json:"month"`
	Amount  float64 `json:"amount"`  // 实际收益额（元），可正可负。前端用 amount 算出 monthlyRate 同步提交。
	MonthlyRate float64 `json:"monthlyRate"`
	Note    string  `json:"note"`
}

func UpsertInvestment(c *gin.Context) {
	uid := middleware.MustUID(c)
	var req UpsertInvestmentReq
	if !bindJSON(c, &req) {
		return
	}
	if !requireScope(c, req.Scope) {
		return
	}
	if req.Year <= 0 {
		failBadRequest(c, "请填写年份")
		return
	}
	if req.Month < 1 || req.Month > 12 {
		failBadRequest(c, "月份必须在 1~12 之间")
		return
	}
	if req.MonthlyRate == 0 {
		failBadRequest(c, "请填写月收益率")
		return
	}
	var targetID uint64
	var familyID *uint64
	if req.Scope == models.TxScopePersonal {
		targetID = uid
	} else {
		var m models.FamilyMember
		if err := database.DB.Where("user_id = ? AND status = ?", uid, models.MemberStatusActive).First(&m).Error; err != nil {
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "未加入家庭")
			return
		}
		targetID = m.FamilyID
		familyID = &m.FamilyID
	}

	// 投资桶当前余额（投资转账 + 投资收益历史）
	var invExpense, invIncome float64
	database.DB.Model(&models.Transaction{}).
		Where("scope = ? AND type = ? AND category = ?", req.Scope, models.TxTypeTransfer, models.TransferToInvestment).
		Where(func(db *gorm.DB) *gorm.DB {
			if req.Scope == models.TxScopePersonal {
				return db.Where("uid = ?", uid)
			}
			return db.Where("family_id = ?", targetID)
		}).
		Select("COALESCE(SUM(amount),0)").Scan(&invExpense)
	database.DB.Model(&models.Transaction{}).
		Where("scope = ? AND type = ? AND category = ?", req.Scope, models.TxTypeIncome, models.IncomeInvestment).
		Where(func(db *gorm.DB) *gorm.DB {
			if req.Scope == models.TxScopePersonal {
				return db.Where("uid = ?", uid)
			}
			return db.Where("family_id = ?", targetID)
		}).
		Select("COALESCE(SUM(amount),0)").Scan(&invIncome)
	// 找到已有 record
	var old models.InvestmentRecord
	hasOld := database.DB.Where("scope = ? AND target_id = ? AND year = ? AND month = ?", req.Scope, targetID, req.Year, req.Month).First(&old).Error == nil

	// 幂等关联键：同一 scope+target+年月 的自动入账流水唯一
	sourceRef := fmt.Sprintf("inv:%s:%d:%d:%d", req.Scope, targetID, req.Year, req.Month)
	hardRef := fmt.Sprintf("invs:%s:%d:%d:%d", req.Scope, targetID, req.Year, req.Month)

	// —— 文档 §7 月度结算 ——
	// 目标收益率：规划中的投资年收益率（未设置回退 3%）
	var plan models.FinancialPlan
	database.DB.Where("scope = ? AND target_id = ?", req.Scope, targetID).First(&plan)
	targetRate := plan.InvestAnnualRate
	if targetRate <= 0 {
		targetRate = 0.03
	}
	// 投资桶本金 = 累计转入 + 累计收益（不含本期自动入账）
	oldAmount := 0.0
	if hasOld {
		oldAmount = old.Amount
	}
	principal := invExpense + invIncome - oldAmount
	expectGain := principal * targetRate / 12.0
	actualGain := utils.Round2(req.Amount)

	hardSaving := 0.0 // §7.2 超额 30% 转入硬性存储（储蓄桶）
	deficit := 0.0    // §7.3 不足部分（下月可消费扣补）
	if actualGain > expectGain {
		hardSaving = utils.Round2((actualGain - expectGain) * 0.3)
	} else if actualGain < expectGain {
		deficit = utils.Round2(expectGain - actualGain)
	}

	if req.Amount != 0 || hasOld || hardSaving > 0 {
		// 事务内「删旧插新」：以 SourceRef 定位旧自动流水，改备注/多次编辑都不会重复入账
		err := database.DB.Transaction(func(tx *gorm.DB) error {
			if err := tx.Where("source_ref = ?", sourceRef).Delete(&models.Transaction{}).Error; err != nil {
				return err
			}
			if req.Amount != 0 {
				txNew := models.Transaction{
					UID:        uid,
					FamilyID:   familyID,
					Scope:      req.Scope,
					Type:       models.TxTypeIncome,
					Category:   models.IncomeInvestment,
					Amount:     actualGain,
					Note:       "投资月度收益自动入账",
					OccurredAt: time.Date(req.Year, time.Month(req.Month), 1, 0, 0, 0, 0, time.Local).Unix(),
					SourceRef:  sourceRef,
				}
				if err := tx.Create(&txNew).Error; err != nil {
					return err
				}
			}
			// §7.2 超额收益 30% 自动转入硬性存储（储蓄桶，不可消费）——幂等
			if err := tx.Where("source_ref = ?", hardRef).Delete(&models.Transaction{}).Error; err != nil {
				return err
			}
			if hardSaving > 0 {
				hardTx := models.Transaction{
					UID:          uid,
					FamilyID:     familyID,
					Scope:        req.Scope,
					Type:         models.TxTypeTransfer,
					Category:     models.TransferToSaving,
					Amount:       hardSaving,
					SourceBucket: "investment", // 从投资桶转出（桶间转移）
					Note:         "投资超额收益 30% 自动转入硬性存储",
					OccurredAt:   time.Date(req.Year, time.Month(req.Month), 1, 0, 0, 0, 0, time.Local).Unix(),
					SourceRef:    hardRef,
				}
				if err := tx.Create(&hardTx).Error; err != nil {
					return err
				}
			}
			return nil
		})
		if err != nil {
			failSave(c)
			return
		}
	}

	// upsert record
	var rec models.InvestmentRecord
	if hasOld {
		rec = old
	}
	rec.Scope = req.Scope
	rec.UID = uid
	rec.FamilyID = familyID
	rec.TargetID = targetID
	rec.Year = req.Year
	rec.Month = req.Month
	rec.MonthlyRate = req.MonthlyRate
	rec.Amount = actualGain
	rec.HardSavingTransfer = hardSaving
	rec.Deficit = deficit
	rec.Note = req.Note
	if rec.ID == 0 {
		database.DB.Create(&rec)
	} else {
		database.DB.Save(&rec)
	}
	utils.OK(c, rec)
}

func ListInvestments(c *gin.Context) {
	uid := middleware.MustUID(c)
	scope := c.DefaultQuery("scope", models.TxScopePersonal)
	var targetID uint64
	if scope == models.TxScopePersonal {
		targetID = uid
	} else {
		var m models.FamilyMember
		if err := database.DB.Where("user_id = ? AND status = ?", uid, models.MemberStatusActive).First(&m).Error; err != nil {
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "未加入家庭")
			return
		}
		targetID = m.FamilyID
	}
	var list []models.InvestmentRecord
	database.DB.Where("scope = ? AND target_id = ?", scope, targetID).Order("year DESC, month DESC").Find(&list)
	utils.OK(c, list)
}

// GetCurrentInvestment 获取当月投资记录
func GetCurrentInvestment(c *gin.Context) {
	uid := middleware.MustUID(c)
	scope := c.DefaultQuery("scope", models.TxScopePersonal)
	var targetID uint64
	if scope == models.TxScopePersonal {
		targetID = uid
	} else {
		var m models.FamilyMember
		if err := database.DB.Where("user_id = ? AND status = ?", uid, models.MemberStatusActive).First(&m).Error; err != nil {
			utils.OK(c, nil)
			return
		}
		targetID = m.FamilyID
	}
	now := time.Now()
	var rec models.InvestmentRecord
	err := database.DB.Where("scope = ? AND target_id = ? AND year = ? AND month = ?", scope, targetID, now.Year(), int(now.Month())).First(&rec).Error
	if err != nil {
		utils.OK(c, nil)
		return
	}
	utils.OK(c, rec)
}

// InvestmentSettlement 投资年度汇算
// 计算上一年度的年化收益率，与预期收益率对比
// 未达标部分平均分摊到本年度每月消费桶扣除，自动转入投资桶
func InvestmentSettlement(c *gin.Context) {
	uid := middleware.MustUID(c)
	scope := c.DefaultQuery("scope", models.TxScopePersonal)
	var targetID uint64
	var familyID *uint64
	if scope == models.TxScopePersonal {
		targetID = uid
	} else {
		var m models.FamilyMember
		if err := database.DB.Where("user_id = ? AND status = ?", uid, models.MemberStatusActive).First(&m).Error; err != nil {
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "未加入家庭")
			return
		}
		targetID = m.FamilyID
		familyID = &m.FamilyID
	}

	// 读取规划（获取预期年化收益率）
	var plan models.FinancialPlan
	database.DB.Where("scope = ? AND target_id = ?", scope, targetID).First(&plan)
	targetRate := plan.InvestAnnualRate
	if targetRate <= 0 {
		targetRate = 0.03 // 默认3%
	}

	now := time.Now()
	// 年投资汇算 = 本年度（此前取 now.Year()-1 导致显示「2025年投资汇算」且数据为空）
	year := now.Year()

	// 获取本年度所有投资记录
	var records []models.InvestmentRecord
	database.DB.Where("scope = ? AND target_id = ? AND year = ?", scope, targetID, year).
		Order("month ASC").Find(&records)

	// 本年度投资本金总额（从交易记录中统计转入投资桶的金额）
	yearStart := time.Date(year, 1, 1, 0, 0, 0, 0, time.Local).Unix()
	yearEnd := time.Date(year+1, 1, 1, 0, 0, 0, 0, time.Local).Unix()

	var totalPrincipal float64
	q := database.DB.Model(&models.Transaction{}).
		Where("type = ? AND category = ? AND occurred_at >= ? AND occurred_at < ?",
			models.TxTypeTransfer, models.TransferToInvestment, yearStart, yearEnd)
	if scope == models.TxScopePersonal {
		q = q.Where("uid = ?", uid)
	} else if familyID != nil {
		q = q.Where("family_id = ?", *familyID)
	}
	q.Select("COALESCE(SUM(amount),0)").Scan(&totalPrincipal)

	// 计算上一年度实际收益总额
	var totalProfit float64
	for _, r := range records {
		totalProfit += r.Amount
	}

	// 计算年化收益率
	actualRate := 0.0
	if totalPrincipal > 0 {
		actualRate = totalProfit / totalPrincipal
	}

	// 计算差额
	expectedProfit := totalPrincipal * targetRate
	deficit := expectedProfit - totalProfit // 正数=未达标，负数=超额

	// 本年度每月应扣除金额（仅未达标时）
	monthlyDeduction := 0.0
	if deficit > 0 {
		monthlyDeduction = deficit / 12.0
	}

	// 本年度已执行的扣除月数（从投资收益记录中推算）
	var currentYearRecords int64
	database.DB.Model(&models.InvestmentRecord{}).
		Where("scope = ? AND target_id = ? AND year = ?", scope, targetID, now.Year()).
		Count(&currentYearRecords)

	utils.OK(c, gin.H{
		"year":               year,
		"hasRecords":         totalPrincipal > 0 || len(records) > 0,
		"targetRate":         targetRate,
		"actualRate":         actualRate,
		"totalPrincipal":     totalPrincipal,
		"totalProfit":        totalProfit,
		"expectedProfit":     expectedProfit,
		"deficit":            deficit,
		"monthlyDeduction":   monthlyDeduction,
		"currentYearMonths":  currentYearRecords,
		"records":            records,
	})
}

// CheckBigPurchase 按当前可承担现金判定可购买项，触发通知（不代替用户标记"已购买"）
func CheckBigPurchase(c *gin.Context) {
	uid := middleware.MustUID(c)
	scope := c.DefaultQuery("scope", models.TxScopePersonal)
	var familyID *uint64
	if scope == models.TxScopeFamily {
		var m models.FamilyMember
		if err := database.DB.Where("user_id = ? AND status = ?", uid, models.MemberStatusActive).First(&m).Error; err != nil {
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "未加入家庭")
			return
		}
		familyID = &m.FamilyID
	}
	fs := services.NewFinanceService(database.DB)
	ov, err := fs.GetOverview(scope, uid, familyID)
	if err != nil {
		failLoad(c)
		return
	}
	var targetID uint64
	if scope == models.TxScopePersonal {
		targetID = uid
	} else {
		targetID = *familyID
	}
	// 大件可占用比例（来自规划，默认 0.5）：可购买阈值 = 现金 × 比例
	ratio := 1.0
	var plan models.FinancialPlan
	if err := database.DB.Where("scope = ? AND target_id = ?", scope, targetID).First(&plan).Error; err == nil && plan.BigPurchaseRatio > 0 && plan.BigPurchaseRatio <= 1 {
		ratio = plan.BigPurchaseRatio
	}
	var plans []models.PurchasePlan
	database.DB.Where("scope = ? AND target_id = ? AND achieved = ?", scope, targetID, false).Order("priority ASC").Find(&plans)

	ns := services.NewNotifyService(database.DB)
	// 大件可占用阈值 = 可用现金 × 比例；可用现金 = 待支配 + 消费额度桶余额（两者都可支付大件）
	availCash := ov.RemainingBudget + ov.ConsumptionBalance
	limit := availCash * ratio
	triggered := []string{}
	now := time.Now().Unix()
	for i := range plans {
		if plans[i].Price > limit {
			continue
		}
		// 可购买通知 7 天去重；Achieved 仅代表"已购买"，由用户在计划上手动标记
		if plans[i].NotifiedAt != nil && now-*plans[i].NotifiedAt < 7*24*3600 {
			continue
		}
		plans[i].NotifiedAt = &now
		database.DB.Save(&plans[i])
		// 通知全体相关成员（家庭 scope 广播）
		if scope == models.TxScopeFamily && familyID != nil {
			var members []models.FamilyMember
			database.DB.Where("family_id = ? AND status = ?", *familyID, models.MemberStatusActive).Find(&members)
			for _, mem := range members {
				_ = ns.PushTo(mem.UserID, models.NotifyTypeBigPurchase, map[string]string{"名称": plans[i].Name}, "")
			}
		} else {
			_ = ns.PushTo(uid, models.NotifyTypeBigPurchase, map[string]string{"名称": plans[i].Name}, "")
		}
		triggered = append(triggered, plans[i].Name)
	}
	utils.OK(c, gin.H{"triggered": triggered, "cashAvailable": limit})
}
