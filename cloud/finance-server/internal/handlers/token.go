package handlers

import (
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/yourname/family-finance/backend/internal/auth"
	"github.com/yourname/family-finance/backend/internal/database"
	"github.com/yourname/family-finance/backend/internal/middleware"
	"github.com/yourname/family-finance/backend/internal/models"
	"github.com/yourname/family-finance/backend/internal/utils"
)

// 外部访问密钥（Personal Access Token）管理接口。
//
// 安全边界：
//   - 只能用 App 身份（uid / 登录会话）管理；用密钥本身调这里会被 403，
//     防止密钥泄露后被用来续期 / 再生成新密钥。
//   - 创建响应是唯一一次返回明文 token 的地方；列表只回前缀等展示字段。
//   - 外部密钥只能以普通用户身份访问业务接口，永不进入 /api/admin/*。

const (
	maxAPITokensPerUser = 20
	apiTokenNameMaxLen  = 32
)

// apiTokenView 列表 / 创建响应里的密钥展示结构（绝不含 TokenHash）。
type apiTokenView struct {
	ID         uint64     `json:"id"`
	Name       string     `json:"name"`
	Prefix     string     `json:"prefix"`
	Scope      string     `json:"scope"`
	LastUsedAt *time.Time `json:"lastUsedAt,omitempty"`
	ExpiresAt  *time.Time `json:"expiresAt,omitempty"`
	CreatedAt  time.Time  `json:"createdAt"`
}

func apiTokenViewOf(t *models.APIToken) apiTokenView {
	return apiTokenView{
		ID:         t.ID,
		Name:       t.Name,
		Prefix:     t.Prefix,
		Scope:      t.Scope,
		LastUsedAt: t.LastUsedAt,
		ExpiresAt:  t.ExpiresAt,
		CreatedAt:  t.CreatedAt,
	}
}

// requireInteractive 拒绝用外部密钥管理密钥（必须回到 App / 登录会话）。
func requireInteractive(c *gin.Context) bool {
	if middleware.MustAuthKind(c) == middleware.AuthKindAPIKey {
		utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "外部访问密钥不能管理密钥，请在 App 内操作")
		return false
	}
	return true
}

// ListAPITokens 列出当前用户未撤销的外部访问密钥（含已过期的，便于用户看到并清理）。
func ListAPITokens(c *gin.Context) {
	if !requireInteractive(c) {
		return
	}
	uid := middleware.MustUID(c)
	var rows []models.APIToken
	if err := database.DB.
		Where("user_id = ? AND revoked_at IS NULL", uid).
		Order("id DESC").Find(&rows).Error; err != nil {
		utils.Fail(c, http.StatusInternalServerError, utils.CodeServer, utils.MsgLoadFailed)
		return
	}
	list := make([]apiTokenView, 0, len(rows))
	for i := range rows {
		list = append(list, apiTokenViewOf(&rows[i]))
	}
	utils.OK(c, gin.H{"list": list})
}

// CreateAPITokenReq 创建请求：name 备注，scope read|write，expiresInDays 0=永久 / 30 / 90 / 365。
type CreateAPITokenReq struct {
	Name          string `json:"name"`
	Scope         string `json:"scope"`
	ExpiresInDays int    `json:"expiresInDays"`
}

// CreateAPIToken 生成一个外部访问密钥；明文只在本次响应返回。
func CreateAPIToken(c *gin.Context) {
	if !requireInteractive(c) {
		return
	}
	uid := middleware.MustUID(c)
	var req CreateAPITokenReq
	if err := c.ShouldBindJSON(&req); err != nil {
		utils.Fail(c, http.StatusBadRequest, utils.CodeBadRequest, utils.MsgRequestFormat)
		return
	}
	name := strings.TrimSpace(req.Name)
	if name == "" {
		name = "外部访问"
	}
	if len([]rune(name)) > apiTokenNameMaxLen {
		utils.Fail(c, http.StatusBadRequest, utils.CodeBadRequest, "备注最多 32 个字")
		return
	}
	scope := strings.ToLower(strings.TrimSpace(req.Scope))
	if scope == "" {
		scope = models.APITokenScopeRead
	}
	if scope != models.APITokenScopeRead && scope != models.APITokenScopeWrite {
		utils.Fail(c, http.StatusBadRequest, utils.CodeBadRequest, "权限只能是只读或读写")
		return
	}
	var expiresAt *time.Time
	switch req.ExpiresInDays {
	case 0:
		// 永久有效，直到手动撤销
	case 30, 90, 365:
		t := time.Now().AddDate(0, 0, req.ExpiresInDays)
		expiresAt = &t
	default:
		utils.Fail(c, http.StatusBadRequest, utils.CodeBadRequest, "有效期只能选择 30 天、90 天、365 天或永久")
		return
	}

	var active int64
	if err := database.DB.Model(&models.APIToken{}).
		Where("user_id = ? AND revoked_at IS NULL", uid).Count(&active).Error; err != nil {
		utils.Fail(c, http.StatusInternalServerError, utils.CodeServer, utils.MsgSaveFailed)
		return
	}
	if active >= maxAPITokensPerUser {
		utils.Fail(c, http.StatusBadRequest, utils.CodeBadRequest, "最多创建 20 个外部访问密钥，请先撤销不用的")
		return
	}

	raw, err := auth.NewAPIToken()
	if err != nil {
		utils.Fail(c, http.StatusInternalServerError, utils.CodeServer, utils.MsgSaveFailed)
		return
	}
	row := models.APIToken{
		UserID:    uid,
		Name:      name,
		TokenHash: auth.APITokenHash(raw),
		Prefix:    auth.APITokenPrefixOf(raw),
		Scope:     scope,
		ExpiresAt: expiresAt,
	}
	if err := database.DB.Create(&row).Error; err != nil {
		utils.Fail(c, http.StatusInternalServerError, utils.CodeServer, utils.MsgSaveFailed)
		return
	}
	utils.OK(c, gin.H{
		"token": raw, // 唯一一次返回明文
		"item":  apiTokenViewOf(&row),
	})
}

// RevokeAPIToken 撤销一个外部访问密钥（只能撤销自己的）。
func RevokeAPIToken(c *gin.Context) {
	if !requireInteractive(c) {
		return
	}
	uid := middleware.MustUID(c)
	id, err := strconv.ParseUint(c.Param("id"), 10, 64)
	if err != nil || id == 0 {
		utils.Fail(c, http.StatusBadRequest, utils.CodeBadRequest, utils.MsgRequestFormat)
		return
	}
	now := time.Now()
	res := database.DB.Model(&models.APIToken{}).
		Where("id = ? AND user_id = ? AND revoked_at IS NULL", id, uid).
		Update("revoked_at", now)
	if res.Error != nil {
		utils.Fail(c, http.StatusInternalServerError, utils.CodeServer, utils.MsgOpFailed)
		return
	}
	if res.RowsAffected == 0 {
		utils.Fail(c, http.StatusNotFound, utils.CodeNotFound, "密钥不存在或已撤销")
		return
	}
	utils.OK(c, gin.H{"ok": true})
}
