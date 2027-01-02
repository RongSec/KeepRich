package services

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"time"

	"github.com/yourname/family-finance/backend/config"
	"github.com/yourname/family-finance/backend/internal/models"
	"github.com/yourname/family-finance/backend/internal/utils"
	"gorm.io/gorm"
)

// FinanceService 财务预规划相关计算与判定
type FinanceService struct{ DB *gorm.DB }

func NewFinanceService(db *gorm.DB) *FinanceService { return &FinanceService{DB: db} }

// applyScopeQuery 为查询应用 scope 条件
// 个人：只查 uid 的数据
// 家庭：聚合所有活跃成员的个人数据 + 家庭数据
func (s *FinanceService) applyScopeQuery(q *gorm.DB, scope string, uid uint64, familyID *uint64) *gorm.DB {
	if scope == models.TxScopePersonal {
		// 个人 = 我记的账（含家庭 scope 记录），与账单列表口径一致
		return q.Where("uid = ?", uid)
	}
	// 家庭：获取所有活跃成员的 uid
	var memberIDs []uint64
	s.DB.Model(&models.FamilyMember{}).
		Where("family_id = ? AND status = ?", *familyID, models.MemberStatusActive).
		Pluck("user_id", &memberIDs)
	if len(memberIDs) == 0 {
		memberIDs = []uint64{0}
	}
	return q.Where("(scope = 'personal' AND uid IN ?) OR (scope = 'family' AND family_id = ?)",
		memberIDs, *familyID)
}

// OverviewData 总览数据
type OverviewData struct {
	// 三大资产池
	TotalCash          float64 `json:"totalCash"`          // 现金 = 累计收入 - 累计日常消费
	TotalHousingFund   float64 `json:"totalHousingFund"`   // 公积金（单独展示）
	TotalWealthProduct float64 `json:"totalWealthProduct"` // 未来利益（折现到当下）

	// 6 大分配桶的当前余额（来自记账聚合）
	SavingBalance     float64 `json:"savingBalance"`     // 储蓄
	InvestmentBalance float64 `json:"investmentBalance"` // 长远投资（含收益复利）
	EmergencyBalance  float64 `json:"emergencyBalance"`  // 应急备用金
	PensionBalance    float64 `json:"pensionBalance"`    // 养老金
	DailySpent        float64 `json:"dailySpent"`        // 本月日常消费
	// 全量累计（用于家庭总财富）
	CumulativeIncome float64 `json:"cumulativeIncome"` // 累计收入
	CumulativeDaily  float64 `json:"cumulativeDaily"`  // 累计日常消费

	// 目标
	EmergencyTarget float64 `json:"emergencyTarget"`
	PensionTarget   float64 `json:"pensionTarget"`

	// 完成度与预估月数
	EmergencyPct        float64 `json:"emergencyPct"`        // 0-1
	EmergencyMonthsLeft int     `json:"emergencyMonthsLeft"` // 0 表示已达成
	PensionPct          float64 `json:"pensionPct"`
	PensionMonthsLeft   int     `json:"pensionMonthsLeft"`

	// 关键指标
	WorryFreePerBuy     float64 `json:"worryFreePerBuy"`     // 最大单笔消费 = (总财富+年薪×20)/10000，单位：元
	AnnualIncome        float64 `json:"annualIncome"`        // 年薪（工资+公积金年化）
	MonthlyConsumable   float64 `json:"monthlyConsumable"`   // 本月可消费配额（= 本月工资 × 消费比例，不含结转入）
	MonthConsumableLeft float64 `json:"monthConsumableLeft"` // 本月剩余可消费
	//   v0.5.1 口径变更：= ConsumptionBalance（消费额度桶当前余额，含结转入/月末结转机制），
	//   不再用「配额 − 本月日常消费 − 上月投资缺口」的旧口径。
	SavingCarryOver float64 `json:"savingCarryOver"` // 上月剩余沉淀到储蓄的金额
	RemainingBudget float64 `json:"remainingBudget"` // 剩余待支配（= 待支配可用来存钱的余额）

	// 消费额度桶（consumption）——按月推演派生，不落库。
	// 余额口径：bal(M) = autoIn(M) + carryIn(M) − spend(M)；
	// 月末结转（已结束月份）：把当月余额与消费负债桶合并为合计 total = bal + 负债桶，再对半分：
	//   total > 0 → 下月 carryIn=total×0.5、refund=total×0.5（回流待支配），负债桶清零；
	//   total ≤ 0 → 下月 carryIn=total×0.5（负数扣减下月额度），另一半留在消费负债桶，
	//               下月月初再与当月余额合并参与分配。
	ConsumptionBalance float64 `json:"consumptionBalance"` // 消费额度桶当前余额（= bal(当前月)），即「剩余可消费」
	ConsumptionAutoIn  float64 `json:"consumptionAutoIn"`  // 本月自动入账 = 本月工资收入 × 计划消费比例（视为从待支配转入）
	ConsumptionCarryIn float64 `json:"consumptionCarryIn"` // 本月结转入（上月末结算分配给本月的额度，可能为负）
	ConsumptionSpend   float64 `json:"consumptionSpend"`   // 本月消费桶已支出（含多来源明细中 bucket=consumption 部分）
	ConsumptionRefund  float64 `json:"consumptionRefund"`  // 月末结转回流累计（仅已结束月份；本月未到月末不计入）
	// 消费桶负债（历史超支尚未分配完的部分）：月末把余额与负债桶合并后对半分，
	// 一半作为 carryIn 结转入本月扣减额度，另一半留在消费负债桶，下月月初继续参与合并分配。
	ConsumptionOverspend float64 `json:"consumptionOverspend"` // 本月月初参与分配的累计欠债（≤0；= 本月结转入 + 消费负债桶，无欠债时为 0）
	ConsumptionDebt      float64 `json:"consumptionDebt"`      // 消费负债桶当前余额（≤0；月初结算后留下、尚未分配的一半欠债）

	// 现金池（待支配）构成明细，供"剩余待支配"弹窗展示
	// 校验口径自洽：CashPoolIncome − CashPoolTransfer − CashPoolExpense ≡ RemainingBudget
	CashPoolIncome   float64 `json:"cashPoolIncome"`   // 累计进入待支配的收入（工资+意外+投资收益+过往存款）
	CashPoolTransfer float64 `json:"cashPoolTransfer"` // 累计分配进桶净额（存钱转账 + 消费额度自动入账 − 月末结转回流）
	CashPoolExpense  float64 `json:"cashPoolExpense"`  // 累计现金来源支出（不含任何桶来源支出）

	// 剩余待支配（当月口径）：继承 + 本月收入 − 本月存钱 − 本月支出
	CashPoolCarryIn       float64 `json:"cashPoolCarryIn"`       // 继承：本月之前的待支配（上月结余）
	CashPoolIncomeMonth   float64 `json:"cashPoolIncomeMonth"`   // 本月进入待支配的收入（不含公积金）
	CashPoolTransferMonth float64 `json:"cashPoolTransferMonth"` // 本月存钱（转入各桶）
	CashPoolExpenseMonth  float64 `json:"cashPoolExpenseMonth"`  // 本月现金来源支出

	// 未来财富（不含债务，仅未来利益折现）— 用于 2x2 卡片阵列
	FutureWealth float64 `json:"futureWealth"`

	// 家庭总财富
	// 总财富 = (累计收入 - 累计日常消费) + 投资桶余额 + 公积金 + 未来利益折现 - 待还款
	TotalWealth float64 `json:"totalWealth"`
	// 总还进度（聚合）
	TotalPending         float64 `json:"totalPending"`
	TotalProgressPct     float64 `json:"totalProgressPct"`
	TotalRemainingMonths int     `json:"totalRemainingMonths"`
	EstimatedPayoffAt    int64   `json:"estimatedPayoffAt"`

	// 月度分配
	Allocation Allocation `json:"allocation"`

	// 大件前 5（按优先级，含预估完成所需月数）
	TopPurchases []PurchaseProjection `json:"topPurchases"`
}

type Allocation struct {
	MonthlyIncome    float64 `json:"monthlyIncome"`    // 本月已实现工资收入
	AvgMonthlyIncome float64 `json:"avgMonthlyIncome"` // 月均工资收入（近 12 个月 / 有收入月数），估算以此为准
	LoanRatio        float64 `json:"loanRatio"`        // 还贷比例（= 当前分配下的剩余）
	Loan             float64 `json:"loan"`
	Saving           float64 `json:"saving"`
	Investment       float64 `json:"investment"`
	Emergency        float64 `json:"emergency"`
	Pension          float64 `json:"pension"`
	Consumption      float64 `json:"consumption"`
	Overspend        float64 `json:"overspend"`
	InvestmentGap    float64 `json:"investmentGap"`
	InvestmentExcess float64 `json:"investmentExcess"`

	// 本月已入桶金额（按 category 累计）
	SavingThisMonth      float64 `json:"savingThisMonth"`
	InvestmentThisMonth  float64 `json:"investmentThisMonth"`
	EmergencyThisMonth   float64 `json:"emergencyThisMonth"`
	PensionThisMonth     float64 `json:"pensionThisMonth"`
	ConsumptionThisMonth float64 `json:"consumptionThisMonth"`
	// 本月应入桶金额（按 plan 比例计算）
	SavingTarget      float64 `json:"savingTarget"`
	InvestmentTarget  float64 `json:"investmentTarget"`
	EmergencyTarget   float64 `json:"emergencyTarget"`
	PensionTarget     float64 `json:"pensionTarget"`
	ConsumptionTarget float64 `json:"consumptionTarget"`
}

type PurchaseProjection struct {
	ID              uint64  `json:"id"`
	Name            string  `json:"name"`
	Price           float64 `json:"price"`
	Priority        int     `json:"priority"`
	EstimatedMonths int     `json:"estimatedMonths"` // 0 表示已达成
	Achievable      bool    `json:"achievable"`
}

// GetOverview scope=personal 时传 uid；scope=family 时传 familyID
func (s *FinanceService) GetOverview(scope string, uid uint64, familyID *uint64) (*OverviewData, error) {
	if scope != models.TxScopePersonal && scope != models.TxScopeFamily {
		return nil, errors.New("invalid scope")
	}

	// 全部使用直接 SUM 查询（与 sumScopeBetween 相同模式），避免 GROUP BY + Rows/Scan 的潜在问题
	var expenseSum, cumulativeDaily float64
	_ = s.sumScopeAll(scope, uid, familyID, models.TxTypeExpense, &expenseSum)
	_ = s.sumScopeCategory(scope, uid, familyID, models.TxTypeExpense, models.ExpenseDaily, &cumulativeDaily)

	// 桶余额 = 存钱（转账）累计 + 息金（按 targetBucket 累计）- 按 sourceBucket 扣减的支出
	var saving, investment, emergency, pension float64
	_ = s.sumScopeCategory(scope, uid, familyID, models.TxTypeTransfer, models.TransferToSaving, &saving)
	_ = s.sumScopeCategory(scope, uid, familyID, models.TxTypeTransfer, models.TransferToInvestment, &investment)
	_ = s.sumScopeCategory(scope, uid, familyID, models.TxTypeTransfer, models.TransferToEmergency, &emergency)
	_ = s.sumScopeCategory(scope, uid, familyID, models.TxTypeTransfer, models.TransferToPension, &pension)
	// 息金按目标桶聚合
	_ = s.sumScopeByTargetBucket(scope, uid, familyID, "saving", &saving)
	_ = s.sumScopeByTargetBucket(scope, uid, familyID, "investment", &investment)
	_ = s.sumScopeByTargetBucket(scope, uid, familyID, "emergency", &emergency)
	_ = s.sumScopeByTargetBucket(scope, uid, familyID, "pension", &pension)

	// 按 sourceBucket 从对应桶扣减支出
	var savingExp, investmentExp, emergencyExp, pensionExp, housingFundExp, consumptionExp float64
	_ = s.sumScopeBySourceBucket(scope, uid, familyID, "saving", &savingExp)
	_ = s.sumScopeBySourceBucket(scope, uid, familyID, "investment", &investmentExp)
	_ = s.sumScopeBySourceBucket(scope, uid, familyID, "emergency", &emergencyExp)
	_ = s.sumScopeBySourceBucket(scope, uid, familyID, "pension", &pensionExp)
	_ = s.sumScopeBySourceBucket(scope, uid, familyID, "housing_fund", &housingFundExp)
	_ = s.sumScopeBySourceBucket(scope, uid, familyID, "consumption", &consumptionExp)
	saving -= savingExp
	investment -= investmentExp
	// 现金来源的支出 = 总支出 - 非现金来源的支出（避免双重扣减）。
	// 花桶的钱只扣桶余额、不再扣减待支配，消费额度桶（consumption）同理。
	nonCashExpense := savingExp + investmentExp + emergencyExp + pensionExp + housingFundExp + consumptionExp
	cumulativeExpense := expenseSum - nonCashExpense
	if cumulativeExpense < 0 {
		cumulativeExpense = 0
	}
	emergency -= emergencyExp
	pension -= pensionExp
	// 桶间转移（文档 §7.2 超额 30% 转入储蓄桶）：带 source_bucket 的 transfer 从来源桶扣减
	// 储蓄桶增量已由 TransferToSaving 分类累计覆盖，这里只负责扣减来源桶
	var savingTransferOut, investmentTransferOut, emergencyTransferOut, pensionTransferOut float64
	_ = s.sumScopeTransferOut(scope, uid, familyID, "saving", &savingTransferOut)
	_ = s.sumScopeTransferOut(scope, uid, familyID, "investment", &investmentTransferOut)
	_ = s.sumScopeTransferOut(scope, uid, familyID, "emergency", &emergencyTransferOut)
	_ = s.sumScopeTransferOut(scope, uid, familyID, "pension", &pensionTransferOut)
	saving -= savingTransferOut
	investment -= investmentTransferOut
	emergency -= emergencyTransferOut
	pension -= pensionTransferOut

	var incomeSum, housingFund float64
	_ = s.sumScopeAll(scope, uid, familyID, models.TxTypeIncome, &incomeSum)
	// 公积金桶 = 当月公积金 + 过往公积金
	var currentHousingFund, pastHousingFund float64
	_ = s.sumScopeCategory(scope, uid, familyID, models.TxTypeIncome, models.IncomeHousingFund, &currentHousingFund)
	_ = s.sumScopeCategory(scope, uid, familyID, models.TxTypeIncome, models.IncomePastHousing, &pastHousingFund)
	housingFund = currentHousingFund + pastHousingFund

	// 公积金余额扣减已从公积金来源支付的支出
	housingFund -= housingFundExp
	if housingFund < 0 {
		housingFund = 0
	}

	// 不计入现金池的收入（公积金+过往公积金，因为公积金有独立账户）
	// 过往存款、意外收入纳入个人总财富（通过 totalCash）
	nonSalaryIncome := currentHousingFund + pastHousingFund

	// 现金池：累计收入 - 不计入现金的收入 - 现金来源的支出 - 存钱总额
	var totalTransfer float64
	_ = s.sumScopeAll(scope, uid, familyID, models.TxTypeTransfer, &totalTransfer)
	totalCash := incomeSum - nonSalaryIncome - cumulativeExpense - totalTransfer
	if totalCash < 0 {
		totalCash = 0
	}

	// 年薪 / 月均计算：**只算工资**。
	// 公积金进独立账户、不参与分配，计进来会让月均虚高、分配额对不上
	// （用户口径：公积金不算）。过往公积金/过往存款/意外收入同样不计入。
	yearAgo := time.Now().AddDate(-1, 0, 0).Unix()
	var salaryIncome float64
	_ = s.sumScopeAfter(scope, uid, familyID, models.TxTypeIncome, models.IncomeSalary, yearAgo, &salaryIncome)
	baseIncome := salaryIncome

	// 实际有工资的月数（与 baseIncome 同一口径）
	mq := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND category IN ? AND occurred_at >= ?",
			models.TxTypeIncome,
			[]string{models.IncomeSalary}, yearAgo)
	mq = s.applyScopeQuery(mq, scope, uid, familyID)
	activeMonths := CountDistinctMonths(mq)
	if activeMonths < 1 {
		activeMonths = 1
	}
	annualIncome := utils.Round2(baseIncome / float64(activeMonths) * 12.0)

	plan, err := s.getPlan(scope, uid, familyID)
	if err != nil {
		return nil, err
	}

	// 本月已实现工资收入（桶分配仅基于工资，不含公积金、过往存款、意外收入等）
	now := time.Now()
	// 消费额度桶按月推演（autoIn = 工资 × 消费比例；实时推演不落库）
	ledger := s.consumptionLedger(scope, uid, familyID, now, plan.ConsumptionRatio)
	monthStart := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, now.Location()).Unix()
	var monthlyIncome float64
	_ = s.sumScopeAfter(scope, uid, familyID, models.TxTypeIncome, models.IncomeSalary, monthStart, &monthlyIncome)

	// 本月已支出
	var monthExpense float64
	_ = s.sumScopeAfter(scope, uid, familyID, models.TxTypeExpense, "", monthStart, &monthExpense)

	// 月均工资收入：近 12 个月工资 / 有收入的月数（只记录 1 个月时就是该月收入）。
	// 所有「每月应分配多少 / 还需多久」统一以月均为基准 —— 按月会随发薪日和月份波动，
	// 均值随时间推移逐渐收敛到更精确的数值。
	avgIncome := utils.Round2(annualIncome / 12.0)
	alloc := Allocation{
		MonthlyIncome:    monthlyIncome,
		AvgMonthlyIncome: avgIncome,
		LoanRatio:        plan.LoanRatio,
		// 各桶「本月应分配」按**当月已到账工资**算：可消费金额是动态的，
		// 实际到手多少就按比例分多少（月均只用于"还需多久"这类估算）。
		Loan:              monthlyIncome * plan.LoanRatio,
		Saving:            monthlyIncome * plan.SavingRatio,
		Investment:        monthlyIncome * plan.InvestmentRatio,
		Emergency:         monthlyIncome * plan.EmergencyRatio,
		Pension:           monthlyIncome * plan.PensionRatio,
		Consumption:       monthlyIncome * plan.ConsumptionRatio,
		SavingTarget:      monthlyIncome * plan.SavingRatio,
		InvestmentTarget:  monthlyIncome * plan.InvestmentRatio,
		EmergencyTarget:   monthlyIncome * plan.EmergencyRatio,
		PensionTarget:     monthlyIncome * plan.PensionRatio,
		ConsumptionTarget: monthlyIncome * plan.ConsumptionRatio,
	}
	// 本月已入桶金额（按 transfer 分类）
	nowEnd := now.Unix()
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, models.TransferToSaving, monthStart, nowEnd, &alloc.SavingThisMonth)
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, models.TransferToInvestment, monthStart, nowEnd, &alloc.InvestmentThisMonth)
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, models.TransferToEmergency, monthStart, nowEnd, &alloc.EmergencyThisMonth)
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, models.TransferToPension, monthStart, nowEnd, &alloc.PensionThisMonth)
	// 消费 = 本月总支出 - 偿还贷款（已知的非消费支出）
	var monthLoanRepay float64
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeExpense, models.ExpenseLoanRepay, monthStart, nowEnd, &monthLoanRepay)
	alloc.ConsumptionThisMonth = monthExpense - monthLoanRepay
	if alloc.ConsumptionThisMonth < 0 {
		alloc.ConsumptionThisMonth = 0
	}
	// Consumption 直接按比例计算，不用 leftover 方式
	// alloc.Consumption 已在上面通过 monthlyIncome * plan.ConsumptionRatio 计算

	// 本月日常消费（用于计算本月剩余可消费）
	var monthDaily float64
	_ = s.sumScopeAfter(scope, uid, familyID, models.TxTypeExpense, models.ExpenseDaily, monthStart, &monthDaily)

	// 投资缺口：当月实际收益率 < 目标（文档 §7.1：基于投资桶余额，非月收入）
	monthlyRate, _ := s.monthlyInvestmentRate(scope, uid, familyID, now.Year(), int(now.Month()))
	expectRate := plan.InvestAnnualRate / 12.0
	if monthlyRate < expectRate {
		alloc.InvestmentGap = (expectRate - monthlyRate) * investment
	}

	// 完成度
	emergencyPct := 0.0
	emergencyMonthsLeft := 0
	// 估算用的月收入：优先本月已发工资，还没发（月初/月末发薪）时回落到近 12 个月均值，
	// 否则「剩余时间」在大部分月份都算不出来（旧版会返回 -1）。
	estIncome := avgIncome
	if plan.EmergencyTarget > 0 {
		emergencyPct = clamp01(emergency / plan.EmergencyTarget)
		emergencyMonthsLeft = monthsToTarget(plan.EmergencyRatio, estIncome, plan.EmergencyTarget, emergency)
	}
	pensionPct := 0.0
	pensionMonthsLeft := 0
	if plan.PensionTarget > 0 {
		pensionPct = clamp01(pension / plan.PensionTarget)
		pensionMonthsLeft = monthsToTarget(plan.PensionRatio, estIncome, plan.PensionTarget, pension)
	}

	// 剩余待支配（待支配可用来存钱的余额）。
	// 口径（文档口径对齐）：工资、意外收入、投资收益、过往存款进入待支配（现金池）；
	// 分配进桶（transfer）后即从待支配扣除；花桶的钱只扣桶余额，不再扣减待支配；
	// 只有直接花现金的钱才扣减待支配；公积金有独立账户，不进入待支配。
	// 消费额度（AutoInSum / RefundSum）与额度桶支出都只影响「还能花多少」这个预算，
	// **都不从现金池扣减**：
	//   RemainingBudget = totalCash（= 收入 − 公积金 − 非额度来源支出 − 转入）。

	// 恒等式（供「剩余待支配」弹窗自洽）：
	//   CashPoolIncome − CashPoolTransfer − CashPoolExpense ≡ RemainingBudget
	// 待支配 = 真实现金池，**既不被消费额度扣、也不被额度桶里的消费扣**。
	// 消费额度是「本月可花多少」的动态预算，额度桶里花的钱由额度承担；
	// 两者都不属于"从待支配转出"，所以都不能减少待支配，
	// 否则把一笔账的来源从待支配改到消费额度桶时，已经扣掉的钱回不来。
	// totalCash 已扣「转入桶 + 非额度来源支出」。
	remaining := utils.Round2(totalCash)

	// 剩余待支配（当月口径）：继承（本月之前的待支配）+ 本月收入 − 本月存钱 − 本月支出
	// 继承直接由恒等式倒推：继承 = 剩余 − (本月收入 − 本月存钱 − 本月支出)
	mi, mt, me := s.cashPoolMonthSplit(scope, uid, familyID,
		time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, now.Location()).Unix(), now.Unix())
	// 注意：这里不钳制负值。负数是真实现金池透支的信号，
	// 归零会把"分配超了多少钱"这个事实藏起来（用户明确要求不要简单归零）。
	// 根因见 ConsumptionLedger：消费额度按月扣减，而当月工资尚未入账时
	// 扣减额为 0，此期间的存钱不受额度约束，等工资到账后额度补扣 → 现金池转负。

	// 大件前 5 + 预估月数（口径：储蓄桶余额 × 大件可占用比例 ≥ 价格 即「可购买」；
	// 默认比例 0.5 → 储蓄桶余额达到价格 2 倍即可买；月数按每月储蓄桶平均增幅估算）
	top, _ := s.topPurchaseProjections(scope, uid, familyID, saving, plan)

	// 家庭总财富：现金池 + 投资桶 + 公积金 + 未来利益折现 - 待还款
	// 现金池 = 累计收入 - 累计日常消费（其余 4 桶已转入对应桶余额，不扣减现金）
	wealthProduct := 0.0
	var fb []models.FutureBenefit
	fbQ := s.applyGenericScopeQuery(s.DB, scope, uid, familyID)
	fbQ.Find(&fb)
	for _, b := range fb {
		sm := utils.BenefitSummary(b.PayoutDate, b.PayoutAmount, b.Type, plan.CurrentAge, plan.LifeExpectancy, b.CustomYears, plan.InvestAnnualRate)
		if pv, ok := sm["presentValue"].(float64); ok {
			wealthProduct += pv
		}
	}

	// 待还款总额（聚合 loans）
	totalPending := 0.0
	totalPaidAgg := 0.0
	totalAllAgg := 0.0
	maxRemain := 0
	aggLoans := func(months int, total, paid float64) {
		totalPending += total - paid
		totalPaidAgg += paid
		totalAllAgg += total
		if months > maxRemain {
			maxRemain = months
		}
	}
	var hflist []models.HousingFundLoan
	s.applyGenericScopeQuery(s.DB, scope, uid, familyID).Find(&hflist)
	for _, l := range hflist {
		sm := utils.ComputeLoanSummary(l.Total, l.AnnualRate, l.TermMonths, l.PaidMonths, l.Method)
		aggLoans(sm.RemainingMonths, sm.TotalPayment, sm.PaidAmount)
	}
	var cllist []models.CommercialLoan
	s.applyGenericScopeQuery(s.DB, scope, uid, familyID).Find(&cllist)
	for _, l := range cllist {
		sm := utils.ComputeLoanSummary(l.Total, l.AnnualRate, l.TermMonths, l.PaidMonths, l.Method)
		aggLoans(sm.RemainingMonths, sm.TotalPayment, sm.PaidAmount)
	}
	var bmlist []models.BorrowedMoney
	s.applyGenericScopeQuery(s.DB, scope, uid, familyID).Find(&bmlist)
	for _, l := range bmlist {
		sm := utils.ComputeLoanSummary(l.Total, l.AnnualRate, l.TermMonths, l.PaidMonths, l.Method)
		aggLoans(sm.RemainingMonths, sm.TotalPayment, sm.PaidAmount)
	}

	totalProgressPct := 0.0
	if totalAllAgg > 0 {
		totalProgressPct = totalPaidAgg / totalAllAgg
	}
	estimatedPayoffAt := time.Now().AddDate(0, maxRemain, 0).Unix()

	// 家庭总财富（文档 §8）：待支配 + 消费额度桶 + 4 桶 + 公积金 + 未来利益折现 - 待还款
	// 消费额度桶的钱是真实资产的一部分：桶内花掉只扣桶余额，故此处并入 ledger.Balance。
	// 允许为负：贷款/借款超过资产时，总财富应如实显示负数
	totalWealth := utils.Round2(remaining + ledger.Balance + saving + investment + emergency + pension + housingFund + wealthProduct - totalPending)

	// 最大单笔消费（元）= (总财富 + 年收入 × 20) / 10000
	// 例：年收入 12 万、总财富 20 万 → (200000 + 2400000)/10000 = 260 元
	// 随总财富变化而变化
	worryFree := WorryFreePerBuy(totalWealth, annualIncome)

	// 本月剩余可消费 = 消费额度桶当前余额（v0.5.1 口径变更）。
	// 旧口径「配额 − 本月日常消费 − 上月投资缺口」废弃：月末结转/超支结转
	// 全部由 consumptionLedger 的按月推演承担，花超保留负数便于直观看到超支金额。
	monthConsumableLeft := ledger.Balance

	return &OverviewData{
		TotalCash:            totalCash,
		TotalHousingFund:     housingFund,
		TotalWealthProduct:   wealthProduct,
		SavingBalance:        saving,
		InvestmentBalance:    investment,
		EmergencyBalance:     emergency,
		PensionBalance:       pension,
		DailySpent:           monthDaily,
		CumulativeIncome:     incomeSum,
		CumulativeDaily:      cumulativeDaily,
		EmergencyTarget:      plan.EmergencyTarget,
		PensionTarget:        plan.PensionTarget,
		EmergencyPct:         emergencyPct,
		EmergencyMonthsLeft:  emergencyMonthsLeft,
		PensionPct:           pensionPct,
		PensionMonthsLeft:    pensionMonthsLeft,
		WorryFreePerBuy:      worryFree,
		AnnualIncome:         annualIncome,
		MonthlyConsumable:    alloc.Consumption,
		MonthConsumableLeft:  monthConsumableLeft,
		ConsumptionBalance:   ledger.Balance,
		ConsumptionAutoIn:    ledger.AutoIn,
		ConsumptionCarryIn:   ledger.CarryIn,
		ConsumptionSpend:     ledger.Spend,
		ConsumptionRefund:    ledger.RefundSum,
		ConsumptionOverspend: ledger.OverspendTotal,
		ConsumptionDebt:      ledger.DebtPending,
		SavingCarryOver:      0,
		RemainingBudget:      remaining,
		CashPoolIncome:       utils.Round2(incomeSum - nonSalaryIncome),
		// 累计分配进桶净额 = 存钱转账 + 消费额度自动入账 − 月末结转回流
		CashPoolTransfer:      utils.Round2(totalTransfer),
		CashPoolExpense:       utils.Round2(cumulativeExpense),
		CashPoolCarryIn:       utils.Round2(remaining - (mi - mt - me)),
		CashPoolIncomeMonth:   utils.Round2(mi),
		CashPoolTransferMonth: utils.Round2(mt),
		CashPoolExpenseMonth:  utils.Round2(me),
		FutureWealth:          wealthProduct, // 未来财富（仅未来利益折现，不含债务）
		Allocation:            alloc,
		TopPurchases:          top,
		TotalWealth:           totalWealth,
		TotalPending:          totalPending,
		TotalProgressPct:      totalProgressPct,
		TotalRemainingMonths:  maxRemain,
		EstimatedPayoffAt:     estimatedPayoffAt,
	}, nil
}

// topPurchaseProjections 取前 5 条，按 (priority asc, price desc) 排序。
// 可购买：储蓄桶余额 × 大件可占用比例 ≥ 价格（默认比例 0.5 → 储蓄桶余额达价格 2 倍）。
// 剩余月数 = (价格/比例 − 储蓄桶余额) / 每月储蓄桶平均增幅。
func (s *FinanceService) topPurchaseProjections(scope string, uid uint64, familyID *uint64, cash float64, plan *models.FinancialPlan) ([]PurchaseProjection, error) {
	var list []models.PurchasePlan
	q := s.DB.Where("achieved = ?", false)
	if scope == models.TxScopePersonal {
		q = q.Where("scope = ? AND target_id = ?", models.TxScopePersonal, uid)
	} else {
		// 家庭：获取所有成员的个人计划 + 家庭计划
		var memberIDs []uint64
		s.DB.Model(&models.FamilyMember{}).
			Where("family_id = ? AND status = ?", *familyID, models.MemberStatusActive).
			Pluck("user_id", &memberIDs)
		if len(memberIDs) == 0 {
			memberIDs = []uint64{0}
		}
		q = q.Where("(scope = ? AND target_id IN ?) OR (scope = ? AND target_id = ?)",
			models.TxScopePersonal, memberIDs, models.TxScopeFamily, *familyID)
	}
	if err := q.Order("priority ASC, price DESC").Limit(5).Find(&list).Error; err != nil {
		return nil, err
	}
	out := make([]PurchaseProjection, 0, len(list))
	ratio := plan.BigPurchaseRatio
	if ratio <= 0 || ratio > 1 {
		ratio = 0.5 // 默认：储蓄桶余额达到价格 2 倍即可购买
	}
	// 每月储蓄桶平均增幅（近 12 个月净流入 / 有记账的月数）
	monthlyAdd := s.avgMonthlySavingGrowth(scope, uid, familyID)
	for _, p := range list {
		pp := PurchaseProjection{ID: p.ID, Name: p.Name, Price: p.Price, Priority: p.Priority}
		// 可购买：储蓄桶余额 × 大件可占用比例 ≥ 价格（默认 0.5 → 需达到价格 2 倍）
		if cash*ratio >= p.Price {
			pp.Achievable = true
			pp.EstimatedMonths = 0
		} else if monthlyAdd <= 0 {
			pp.EstimatedMonths = -1 // 没有储蓄增长，无法估算
		} else {
			need := p.Price/ratio - cash // 还差多少储蓄桶余额
			m := need / monthlyAdd
			months := int(m)
			if float64(months) < m {
				months++ // 向上取整
			}
			if months < 1 {
				months = 1
			}
			pp.EstimatedMonths = months
		}
		out = append(out, pp)
	}
	return out, nil
}

// avgMonthlySavingGrowth 每月储蓄桶平均增幅：
// 近 12 个月净流入储蓄桶（转入储蓄 − 储蓄来源支出 − 储蓄桶转出）÷ 有记账的月数（1~12）。
// 没有储蓄动作时返回 0（调用方据此判为无法估算）。
func (s *FinanceService) avgMonthlySavingGrowth(scope string, uid uint64, familyID *uint64) float64 {
	yearAgo := time.Now().AddDate(-1, 0, 0).Unix()

	var in float64
	qi := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND category = ? AND occurred_at >= ?",
			models.TxTypeTransfer, models.TransferToSaving, yearAgo)
	qi = s.applyScopeQuery(qi, scope, uid, familyID)
	qi.Select("COALESCE(SUM(amount),0)").Scan(&in)

	var exp float64
	qe := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND source_bucket = ? AND (source_details IS NULL OR source_details = '') AND occurred_at >= ?",
			models.TxTypeExpense, "saving", yearAgo)
	qe = s.applyScopeQuery(qe, scope, uid, familyID)
	qe.Select("COALESCE(SUM(amount),0)").Scan(&exp)
	// 多来源支出里来自储蓄桶的部分
	var multiExp []models.Transaction
	qm := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND source_details IS NOT NULL AND source_details != '' AND occurred_at >= ?",
			models.TxTypeExpense, yearAgo)
	qm = s.applyScopeQuery(qm, scope, uid, familyID)
	qm.Select("source_details").Find(&multiExp)
	for _, t := range multiExp {
		var details []struct {
			Bucket string  `json:"bucket"`
			Amount float64 `json:"amount"`
		}
		if json.Unmarshal([]byte(t.SourceDetails), &details) == nil {
			for _, d := range details {
				if d.Bucket == "saving" {
					exp += d.Amount
				}
			}
		}
	}

	var out float64
	qo := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND source_bucket = ? AND (source_details IS NULL OR source_details = '') AND occurred_at >= ?",
			models.TxTypeTransfer, "saving", yearAgo)
	qo = s.applyScopeQuery(qo, scope, uid, familyID)
	qo.Select("COALESCE(SUM(amount),0)").Scan(&out)

	net := in - exp - out
	if net <= 0 {
		return 0
	}
	mq := s.DB.Model(&models.Transaction{}).Where("occurred_at >= ?", yearAgo)
	mq = s.applyScopeQuery(mq, scope, uid, familyID)
	months := CountDistinctMonths(mq)
	if months < 1 {
		months = 1
	}
	if months > 12 {
		months = 12
	}
	return net / float64(months)
}

// ChartData 用于前端总览图表
type ChartData struct {
	// 最近 12 个月家庭总财富曲线
	Wealth []WealthPoint `json:"wealth"`
	// 最近 30 天支出分类构成
	CategoryPie []CategorySlice `json:"categoryPie"`
}

type WealthPoint struct {
	Month         string  `json:"month"`       // YYYY-MM
	TotalWealth   float64 `json:"totalWealth"` // 累计净财富
	Saving        float64 `json:"saving"`
	Investment    float64 `json:"investment"`
	Emergency     float64 `json:"emergency"`
	Pension       float64 `json:"pension"`
	WealthProduct float64 `json:"wealthProduct"` // 未来利益折现
	Pending       float64 `json:"pending"`       // 待还款
}

type CategorySlice struct {
	Category string  `json:"category"`
	Label    string  `json:"label"`
	Amount   float64 `json:"amount"`
}

func (s *FinanceService) GetChartData(scope string, uid uint64, familyID *uint64, period string) (*ChartData, error) {
	out := &ChartData{Wealth: []WealthPoint{}, CategoryPie: []CategorySlice{}}
	now := time.Now()

	// 锚定总览：曲线最后一个点必须等于总览卡片上的"总财富"。
	// 原来用"贷款总额汇总 - 累计净收入"各算一套，图上 -660 万、卡片上 -196 万，
	// 用户只会认为其中一个是错的。这里改成以总览为准，历史月份按净现金流回推。
	cur, _ := s.GetOverview(scope, uid, familyID)
	baseWealth := 0.0
	curPending := 0.0
	curWealthProduct := 0.0
	if cur != nil {
		baseWealth = cur.TotalWealth
		curPending = cur.TotalPending
		curWealthProduct = cur.TotalWealthProduct
	}
	var curInc, curExp float64
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeIncome, "", 0, now.Unix(), &curInc)
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeExpense, "", 0, now.Unix(), &curExp)
	curNet := curInc - curExp

	// 累计净财富曲线（支持月/年两种粒度）
	type timePoint struct {
		label string
		end   int64
	}
	var points []timePoint
	if period == "year" {
		// 最近 5 年，每年一个数据点
		for i := 4; i >= 0; i-- {
			year := now.Year() - i
			t := time.Date(year+1, 1, 1, 0, 0, 0, 0, now.Location()) // 次年1月1日
			points = append(points, timePoint{
				label: fmt.Sprintf("%d", year),
				end:   t.Unix(),
			})
		}
	} else {
		// 最近 12 个月（默认）
		for i := 11; i >= 0; i-- {
			t := time.Date(now.Year(), now.Month()-time.Month(i), 1, 0, 0, 0, 0, now.Location())
			end := t.AddDate(0, 1, 0).Unix()
			points = append(points, timePoint{
				label: t.Format("2006-01"),
				end:   end,
			})
		}
	}
	for _, p := range points {
		var inc, exp float64
		_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeIncome, "", 0, p.end, &inc)
		_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeExpense, "", 0, p.end, &exp)
		net := inc - exp
		var sv, iv, em, pn float64
		_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, models.TransferToSaving, 0, p.end, &sv)
		_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, models.TransferToInvestment, 0, p.end, &iv)
		_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, models.TransferToEmergency, 0, p.end, &em)
		_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, models.TransferToPension, 0, p.end, &pn)
		var svI, ivI, emI, pnI float64
		_ = s.sumByBucketBetween(scope, uid, familyID, "saving", 0, p.end, &svI)
		_ = s.sumByBucketBetween(scope, uid, familyID, "investment", 0, p.end, &ivI)
		_ = s.sumByBucketBetween(scope, uid, familyID, "emergency", 0, p.end, &emI)
		_ = s.sumByBucketBetween(scope, uid, familyID, "pension", 0, p.end, &pnI)
		sv += svI
		iv += ivI
		em += emI
		pn += pnI
		out.Wealth = append(out.Wealth, WealthPoint{
			Month: p.label,
			// 当前点用总览口径，历史点按"当时累计净现金流与今天的差"回推
			TotalWealth:   utils.Round2(baseWealth - (curNet - net)),
			Saving:        sv,
			Investment:    iv,
			Emergency:     em,
			Pension:       pn,
			WealthProduct: curWealthProduct,
			Pending:       curPending,
		})
	}

	// 30 天分类
	thirtyAgo := now.AddDate(0, 0, -30).Unix()
	rows, err := s.aggregateByCategoryAfter(scope, uid, familyID, models.TxTypeExpense, thirtyAgo)
	if err != nil {
		return out, nil
	}
	for _, r := range rows {
		out.CategoryPie = append(out.CategoryPie, CategorySlice{
			Category: r.Category,
			Label:    models.CategoryLabel[r.Category],
			Amount:   r.Total,
		})
	}
	return out, nil
}

// 工具
// WorryFreePerBuy 无顾虑单笔（元）= (总财富 + 年收入×20) / 10000。
//
// 全项目**唯一**口径实现：总览展示、超支提醒、超支筛选都必须调用这里，
// 不允许任何地方再手写一遍公式——历史上通知里漏了 /10000，阈值放大一万倍，
// 导致超支提醒永不触发。
func WorryFreePerBuy(totalWealth, annualIncome float64) float64 {
	return utils.Round2((totalWealth + annualIncome*20) / 10000.0)
}

// WorryFreePerBuyFor 按口径直接取「无顾虑单笔」（内部走总览，保证与其他地方一致）。
// 查询失败返回 0（调用方按「不提醒/不过滤」处理）。
func WorryFreePerBuyFor(db *gorm.DB, scope string, uid uint64, familyID *uint64) float64 {
	ov, err := NewFinanceService(db).GetOverview(scope, uid, familyID)
	if err != nil || ov == nil {
		return 0
	}
	return ov.WorryFreePerBuy
}

func clamp01(v float64) float64 {
	if v < 0 {
		return 0
	}
	if v > 1 {
		return 1
	}
	return v
}

func pow(x, n float64) float64 {
	return math.Pow(x, n)
}

// monthsToTarget 估算达到目标所需的月份；monthlyAdd = monthlyIncome * ratio
func monthsToTarget(ratio, monthlyIncome, target, current float64) int {
	if current >= target {
		return 0
	}
	monthlyAdd := monthlyIncome * ratio
	if monthlyAdd <= 0 {
		return -1
	}
	// 向上取整：差 1.2 个月也要算 2 个月才够（截断会低估）。
	m := int(math.Ceil((target - current) / monthlyAdd))
	if m < 1 {
		return 1
	}
	return m
}

// ====== 复用方法 ======
type categorySum struct {
	Category string
	Total    float64
}

func (s *FinanceService) aggregateByCategory(scope string, uid uint64, familyID *uint64, txType string) ([]categorySum, error) {
	q := s.DB.Model(&models.Transaction{}).
		Select("category, COALESCE(SUM(amount),0) AS total").
		Where("type = ?", txType).
		Group("category")
	q = s.applyScopeQuery(q, scope, uid, familyID)
	rows, err := q.Rows()
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []categorySum{}
	for rows.Next() {
		var c categorySum
		if err := rows.Scan(&c.Category, &c.Total); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, nil
}

func (s *FinanceService) aggregateByCategoryAfter(scope string, uid uint64, familyID *uint64, txType string, after int64) ([]categorySum, error) {
	q := s.DB.Model(&models.Transaction{}).
		Select("category, COALESCE(SUM(amount),0) AS total").
		Where("type = ? AND occurred_at >= ?", txType, after).
		Group("category")
	q = s.applyScopeQuery(q, scope, uid, familyID)
	rows, err := q.Rows()
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []categorySum{}
	for rows.Next() {
		var c categorySum
		if err := rows.Scan(&c.Category, &c.Total); err == nil {
			out = append(out, c)
		}
	}
	return out, nil
}

func (s *FinanceService) sumScopeAfter(scope string, uid uint64, familyID *uint64, txType, category string, after int64, out *float64) error {
	q := s.DB.Model(&models.Transaction{}).Where("type = ? AND occurred_at >= ?", txType, after)
	if category != "" {
		q = q.Where("category = ?", category)
	}
	q = s.applyScopeQuery(q, scope, uid, familyID)
	return q.Select("COALESCE(SUM(amount),0)").Scan(out).Error
}

func (s *FinanceService) sumScopeBetween(scope string, uid uint64, familyID *uint64, txType, category string, start, end int64, out *float64) error {
	q := s.DB.Model(&models.Transaction{}).Where("type = ? AND occurred_at >= ? AND occurred_at < ?", txType, start, end)
	if category != "" {
		q = q.Where("category = ?", category)
	}
	q = s.applyScopeQuery(q, scope, uid, familyID)
	return q.Select("COALESCE(SUM(amount),0)").Scan(out).Error
}

// cashPoolMonthSplit 本月进入/离开待支配（现金池）的三项：收入（不含公积金）、存钱、现金来源支出
func (s *FinanceService) cashPoolMonthSplit(scope string, uid uint64, familyID *uint64, start, end int64) (income, transfer, expense float64) {
	var inc, hf, pastHf, tr float64
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeIncome, "", start, end, &inc)
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeIncome, models.IncomeHousingFund, start, end, &hf)
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeIncome, models.IncomePastHousing, start, end, &pastHf)
	_ = s.sumScopeBetween(scope, uid, familyID, models.TxTypeTransfer, "", start, end, &tr)

	q := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND occurred_at >= ? AND occurred_at < ?", models.TxTypeExpense, start, end)
	q = s.applyScopeQuery(q, scope, uid, familyID)
	var txs []models.Transaction
	q.Select("amount", "source_bucket", "source_details").Find(&txs)
	var totalExp, nonCash float64
	for _, t := range txs {
		totalExp += t.Amount
		if t.SourceDetails != "" {
			var details []struct {
				Bucket string  `json:"bucket"`
				Amount float64 `json:"amount"`
			}
			if json.Unmarshal([]byte(t.SourceDetails), &details) == nil {
				for _, d := range details {
					if d.Bucket != "" && d.Bucket != "cash" {
						nonCash += d.Amount
					}
				}
			}
		} else if t.SourceBucket != "" && t.SourceBucket != "cash" {
			nonCash += t.Amount
		}
	}
	expense = totalExp - nonCash
	if expense < 0 {
		expense = 0
	}
	return inc - hf - pastHf, tr, expense
}

// sumScopeCategory 累计指定 type+category 的全量金额（无时间窗口）
func (s *FinanceService) sumScopeCategory(scope string, uid uint64, familyID *uint64, txType, category string, out *float64) error {
	q := s.DB.Model(&models.Transaction{}).Where("type = ? AND category = ?", txType, category)
	q = s.applyScopeQuery(q, scope, uid, familyID)
	return q.Select("COALESCE(SUM(amount),0)").Scan(out).Error
}

// sumScopeAll 累计指定 type 的全量金额（所有 category，无时间窗口）
func (s *FinanceService) sumScopeAll(scope string, uid uint64, familyID *uint64, txType string, out *float64) error {
	q := s.DB.Model(&models.Transaction{}).Where("type = ?", txType)
	q = s.applyScopeQuery(q, scope, uid, familyID)
	return q.Select("COALESCE(SUM(amount),0)").Scan(out).Error
}

// sumScopeByTargetBucket 累计指定 targetBucket 的息金/转账（累加到 *out，不覆盖）
func (s *FinanceService) sumScopeByTargetBucket(scope string, uid uint64, familyID *uint64, bucket string, out *float64) error {
	var sum float64
	q := s.DB.Model(&models.Transaction{}).Where("type = ? AND target_bucket = ?", models.TxTypeIncome, bucket)
	q = s.applyScopeQuery(q, scope, uid, familyID)
	if err := q.Select("COALESCE(SUM(amount),0)").Scan(&sum).Error; err != nil {
		return err
	}
	*out += sum
	return nil
}

// sumByBucketBetween 在时间窗口内累计指定 targetBucket 的息金
func (s *FinanceService) sumByBucketBetween(scope string, uid uint64, familyID *uint64, bucket string, start, end int64, out *float64) error {
	q := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND target_bucket = ? AND occurred_at >= ? AND occurred_at < ?", models.TxTypeIncome, bucket, start, end)
	q = s.applyScopeQuery(q, scope, uid, familyID)
	return q.Select("COALESCE(SUM(amount),0)").Scan(out).Error
}

// sumScopeBySourceBucket 累计指定 sourceBucket 的支出（从对应桶扣减）
// 优先读取 source_details（多来源），无 source_details 时回退到 source_bucket（单来源）
func (s *FinanceService) sumScopeBySourceBucket(scope string, uid uint64, familyID *uint64, bucket string, out *float64) error {
	// 1) 单来源记录（source_bucket 匹配，且无 source_details）
	var singleSum float64
	q := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND source_bucket = ? AND (source_details IS NULL OR source_details = '')", models.TxTypeExpense, bucket)
	q = s.applyScopeQuery(q, scope, uid, familyID)
	if err := q.Select("COALESCE(SUM(amount),0)").Scan(&singleSum).Error; err != nil {
		return err
	}

	// 2) 多来源记录（source_details JSON 中包含该 bucket）
	var multiSum float64
	q2 := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND source_details IS NOT NULL AND source_details != ''", models.TxTypeExpense)
	q2 = s.applyScopeQuery(q2, scope, uid, familyID)
	var txs []models.Transaction
	q2.Select("source_details").Find(&txs)
	for _, tx := range txs {
		var details []struct {
			Bucket string  `json:"bucket"`
			Amount float64 `json:"amount"`
		}
		if err := json.Unmarshal([]byte(tx.SourceDetails), &details); err == nil {
			for _, d := range details {
				if d.Bucket == bucket {
					multiSum += d.Amount
				}
			}
		}
	}

	*out = singleSum + multiSum
	return nil
}

// sumScopeTransferOut 累计从指定桶转出的金额（transfer 且 source_bucket = bucket，桶间转移专用）
func (s *FinanceService) sumScopeTransferOut(scope string, uid uint64, familyID *uint64, bucket string, out *float64) error {
	q := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND source_bucket = ? AND (source_details IS NULL OR source_details = '')", models.TxTypeTransfer, bucket)
	q = s.applyScopeQuery(q, scope, uid, familyID)
	return q.Select("COALESCE(SUM(amount),0)").Scan(out).Error
}

// applyGenericScopeQuery 通用 scope 查询（适用于非 transactions 表，如 loans、benefits 等）
func (s *FinanceService) applyGenericScopeQuery(q *gorm.DB, scope string, uid uint64, familyID *uint64) *gorm.DB {
	if scope == models.TxScopePersonal {
		// 贷款/未来利益等元数据在建家庭时会被【复制】成家庭记录（family_merge），
		// 个人必须只算 scope=personal 的原件，否则原件+复件会让债务翻倍
		// （用户反馈总财富 -355 万：实为 2×贷款总还款）。
		// 注意：交易流水不复制，applyScopeQuery 的个人口径仍为 uid=me（含家庭记账）。
		return q.Where("scope = ? AND uid = ?", models.TxScopePersonal, uid)
	}
	var memberIDs []uint64
	s.DB.Model(&models.FamilyMember{}).
		Where("family_id = ? AND status = ?", *familyID, models.MemberStatusActive).
		Pluck("user_id", &memberIDs)
	if len(memberIDs) == 0 {
		memberIDs = []uint64{0}
	}
	return q.Where("(scope = 'personal' AND uid IN ?) OR (scope = 'family' AND family_id = ?)",
		memberIDs, *familyID)
}

func (s *FinanceService) getPlan(scope string, uid uint64, familyID *uint64) (*models.FinancialPlan, error) {
	var p models.FinancialPlan
	q := s.DB.Where("scope = ?", scope)
	if scope == models.TxScopePersonal {
		q = q.Where("target_id = ?", uid)
	} else {
		q = q.Where("target_id = ?", *familyID)
	}
	if err := q.First(&p).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			cfg := config.C.Plan
			return &models.FinancialPlan{
				Scope:            scope,
				TargetID:         pickTargetID(scope, uid, familyID),
				UID:              uid,
				FamilyID:         familyID,
				EmergencyTarget:  cfg.EmergencyTarget,
				PensionTarget:    cfg.PensionTarget,
				BigPurchaseRatio: cfg.BigPurchaseRatio,
				InvestAnnualRate: cfg.InvestAnnualRate,
				SavingRatio:      0.2,
				InvestmentRatio:  0.2,
				EmergencyRatio:   0.1,
				PensionRatio:     0.1,
				ConsumptionRatio: 0.4,
			}, nil
		}
		return nil, err
	}
	// 还贷比例 = 当前分配下的剩余（1 − 其余各项之和），不接受单独设置：
	// 它对应贷款计算器的可用还贷额，必须与其它分配严格互补。
	others := p.SavingRatio + p.InvestmentRatio + p.EmergencyRatio +
		p.PensionRatio + p.ConsumptionRatio
	if rest := utils.Round2(1 - others); rest >= 0 {
		p.LoanRatio = rest
	} else {
		p.LoanRatio = 0
	}
	return &p, nil
}

func (s *FinanceService) monthlyInvestmentRate(scope string, uid uint64, familyID *uint64, year, month int) (float64, error) {
	var rec models.InvestmentRecord
	q := s.DB.Where("scope = ? AND year = ? AND month = ?", scope, year, month)
	if scope == models.TxScopePersonal {
		q = q.Where("target_id = ?", uid)
	} else {
		q = q.Where("target_id = ?", *familyID)
	}
	if err := q.First(&rec).Error; err != nil {
		return 0, err
	}
	return rec.MonthlyRate, nil
}

func pickTargetID(scope string, uid uint64, familyID *uint64) uint64 {
	if scope == models.TxScopeFamily && familyID != nil {
		return *familyID
	}
	return uid
}

// ====== 消费额度桶（consumption）按月推演 ======
//
// 产品口径（v0.5.1）：
//   autoIn(M)  = 月份 M 的工资收入(category=salary) × plan.ConsumptionRatio，
//                「视为从待支配转入」——不需用户手动存钱，也不新增 transfer 分类；
//   spend(M)   = 月份 M 内从 consumption 桶扣减的支出（含多来源 source_details 中
//                bucket=consumption 的部分）；
//   bal(M)     = autoIn(M) + carryIn(M) − spend(M)；
//   M 月末结算（已结束月份）：
//     total(M) = bal(M) + 消费负债桶(M)（上月末留在桶里、尚未分配的那一半欠债，初始 0），
//     total > 0 → carryIn(M+1) = total×0.5（下月额度），refund(M) = total×0.5（回流待支配），负债桶清零；
//     total ≤ 0 → carryIn(M+1) = total×0.5（负数扣减下月额度），另一半留在负债桶，
//                 M+1 月末再与当月余额合并后对半分配；
//   carryIn(第一个月) = 0，负债桶初值 0，从最早有交易的月份逐月推演到当前月。
//
// 实时推演、不落库、不新增表（消费桶余额是派生量，快照兼容）。
// 月份聚合一次查出后在 Go 里归月（不用数据库方言函数，MySQL/SQLite 通用），无 N+1。

// ConsumptionLedger 消费额度桶按月推演结果
type ConsumptionLedger struct {
	Balance   float64 // 当前（本月）余额 = AutoIn + CarryIn − Spend，即「剩余可消费」
	AutoIn    float64 // 本月自动入账
	CarryIn   float64 // 本月结转入（上月末结转来的额度，可能为负）
	Spend     float64 // 本月消费桶已支出
	AutoInSum float64 // 自动入账累计（含本月；视为从待支配转入的累计扣减）
	RefundSum float64 // 月末结转回流累计 —— 仅已结束月份；本月未到月末尚未结转，不计入
	// 消费桶负债：仅统计历史欠债（进入本月时参与分配的部分），不含本月新发生的超支。
	OverspendTotal float64 // 本月月初参与分配的累计欠债（≤0 = 本月结转入 + 负债桶）
	DebtPending    float64 // 消费负债桶当前余额（≤0）：月初结算后留在桶里、尚未分配的一半欠债
}

// occurredAmount 行聚合中间结构（occurred_at + amount）
type occurredAmount struct {
	OccurredAt int64   `gorm:"column:occurred_at"`
	Amount     float64 `gorm:"column:amount"`
}

// consumptionLedger 按月推演消费额度桶，返回当前余额与各中间量。
// scope 过滤口径与其它桶一致（applyScopeQuery）。
func (s *FinanceService) consumptionLedger(scope string, uid uint64, familyID *uint64, now time.Time, consumptionRatio float64) ConsumptionLedger {
	var out ConsumptionLedger

	// 最早有交易的月份起点
	var minAt int64
	q := s.DB.Model(&models.Transaction{}).Select("COALESCE(MIN(occurred_at),0)")
	q = s.applyScopeQuery(q, scope, uid, familyID)
	_ = q.Scan(&minAt).Error
	if minAt <= 0 {
		return out
	}

	// 1) 工资收入按月（autoIn 的来源），一次聚合
	salaryByMonth := map[string]float64{}
	var salaryRows []occurredAmount
	qs := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND category = ?", models.TxTypeIncome, models.IncomeSalary)
	qs = s.applyScopeQuery(qs, scope, uid, familyID)
	_ = qs.Select("occurred_at, amount").Scan(&salaryRows).Error
	for _, r := range salaryRows {
		salaryByMonth[monthKey(r.OccurredAt)] += r.Amount
	}

	// 2) 消费桶支出按月：单来源 + 多来源明细
	spendByMonth := map[string]float64{}
	var singleRows []occurredAmount
	q1 := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND source_bucket = ? AND (source_details IS NULL OR source_details = '')",
			models.TxTypeExpense, "consumption")
	q1 = s.applyScopeQuery(q1, scope, uid, familyID)
	_ = q1.Select("occurred_at, amount").Scan(&singleRows).Error
	for _, r := range singleRows {
		spendByMonth[monthKey(r.OccurredAt)] += r.Amount
	}
	var multiRows []struct {
		OccurredAt    int64  `gorm:"column:occurred_at"`
		SourceDetails string `gorm:"column:source_details"`
	}
	q2 := s.DB.Model(&models.Transaction{}).
		Where("type = ? AND source_details IS NOT NULL AND source_details != ''", models.TxTypeExpense)
	q2 = s.applyScopeQuery(q2, scope, uid, familyID)
	_ = q2.Select("occurred_at, source_details").Scan(&multiRows).Error
	for _, r := range multiRows {
		var details []struct {
			Bucket string  `json:"bucket"`
			Amount float64 `json:"amount"`
		}
		if err := json.Unmarshal([]byte(r.SourceDetails), &details); err != nil {
			continue
		}
		for _, d := range details {
			if d.Bucket == "consumption" {
				spendByMonth[monthKey(r.OccurredAt)] += d.Amount
			}
		}
	}

	// 3) 从最早交易月逐月推演到当前月
	loc := now.Location()
	cur := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, loc)
	firstT := time.Unix(minAt, 0).In(loc)
	first := time.Date(firstT.Year(), firstT.Month(), 1, 0, 0, 0, 0, loc)
	carry := 0.0 // 本月结转入（上月月末结算时分配给本月的部分）
	debt := 0.0  // 消费负债桶（上月月末结算后留在桶里的部分，≤0）
	autoInSum := 0.0
	refundSum := 0.0
	for m := first; !m.After(cur); m = m.AddDate(0, 1, 0) {
		key := m.Format("2006-01")
		autoIn := utils.Round2(salaryByMonth[key] * consumptionRatio)
		spend := utils.Round2(spendByMonth[key])
		bal := utils.Round2(autoIn + carry - spend)
		if m.Equal(cur) {
			// 当前月：只出中间量，不做月末结转（本月尚未结束）。
			// 本月月初参与分配的累计欠债 = 本月结转入 + 消费负债桶（均为负）；
			// 负债桶里是尚未分配的一半欠债，下月月初再与本月末余额合并分配。
			overspendTotal := utils.Round2(carry + debt)
			debtPending := utils.Round2(debt)
			if overspendTotal >= 0 {
				overspendTotal = 0
				debtPending = 0
			}
			return ConsumptionLedger{
				Balance:        bal,
				AutoIn:         autoIn,
				CarryIn:        utils.Round2(carry),
				Spend:          spend,
				AutoInSum:      utils.Round2(autoInSum + autoIn),
				RefundSum:      utils.Round2(refundSum),
				OverspendTotal: overspendTotal,
				DebtPending:    debtPending,
			}
		}
		// 已结束月份：月末结算 —— 当月余额与消费负债桶合并成 total，再对半分
		autoInSum += autoIn
		total := utils.Round2(bal + debt)
		totalCents := utils.ToCents(total)
		if total > 0 {
			// 结余：一半结转入下月、一半回流待支配（奇数分余下 1 分进回流，保证 carry + refund = total）
			carryCents := totalCents / 2
			carry = utils.FromCents(carryCents)
			refundSum += utils.FromCents(totalCents - carryCents)
			debt = 0
		} else if total < 0 {
			// 欠债：一半结转入下月（负数扣减下月额度），另一半留在消费负债桶，
			// 下月月初再与当月余额合并参与分配（不是免除）。
			// Go 整数除法向零截断，余数（负数）留在负债桶，保证 carry + debt = total。
			carryCents := totalCents / 2
			carry = utils.FromCents(carryCents)
			debt = utils.FromCents(totalCents - carryCents)
		} else {
			carry = 0
			debt = 0
		}
	}
	return out
}

// monthKey 时间戳 → 自然月键（本地时区，与记账写入语义一致）
func monthKey(ts int64) string {
	return time.Unix(ts, 0).Format("2006-01")
}
