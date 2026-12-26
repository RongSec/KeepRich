package handlers

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/glebarez/sqlite"
	"github.com/yourname/family-finance/backend/config"
	"github.com/yourname/family-finance/backend/internal/auth"
	"github.com/yourname/family-finance/backend/internal/database"
	"github.com/yourname/family-finance/backend/internal/middleware"
	"github.com/yourname/family-finance/backend/internal/models"
	"github.com/yourname/family-finance/backend/internal/utils"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

// 外部访问密钥（API Key）测试：
// 创建/列表/吊销 + 只读密钥禁写 + 密钥不能管理密钥 + 吊销后失效 +
// 过期失效 + 不能撤销别人的密钥 + 外部密钥不授予管理员权限。

type tokenTestResp struct {
	Code    int             `json:"code"`
	Message string          `json:"message"`
	Data    json.RawMessage `json:"data"`
}

func tokenTestEnv(t *testing.T) (*gin.Engine, *gorm.DB, uint64) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	dsn := "file:tok_" + strings.ReplaceAll(t.Name(), "/", "_") + "?mode=memory&cache=shared"
	db, err := gorm.Open(sqlite.Open(dsn), &gorm.Config{
		Logger: logger.Default.LogMode(logger.Silent),
	})
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	if sqlDB, err := db.DB(); err == nil {
		sqlDB.SetMaxOpenConns(1)
	}
	if err := db.AutoMigrate(&models.User{}, &models.APIToken{}); err != nil {
		t.Fatalf("migrate: %v", err)
	}
	database.DB = db
	if config.C == nil {
		config.C = &config.Config{}
	}
	u := models.User{Username: "tester", PasswordHash: "x", Role: models.RoleUser}
	if err := db.Create(&u).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	r := gin.New()
	g := r.Group("/api")
	g.Use(middleware.JWT())
	g.GET("/tokens", ListAPITokens)
	g.POST("/tokens", CreateAPIToken)
	g.DELETE("/tokens/:id", RevokeAPIToken)
	g.GET("/ping", func(c *gin.Context) {
		utils.OK(c, gin.H{"uid": middleware.MustUID(c), "kind": middleware.MustAuthKind(c)})
	})
	g.POST("/write", func(c *gin.Context) { utils.OK(c, gin.H{"ok": true}) })
	g.GET("/admin-only", middleware.AdminOnly(), func(c *gin.Context) { utils.OK(c, gin.H{"ok": true}) })
	return r, db, u.ID
}

func doTokenReq(t *testing.T, r http.Handler, method, path string, headers map[string]string, body any) (int, tokenTestResp) {
	t.Helper()
	var buf bytes.Buffer
	if body != nil {
		_ = json.NewEncoder(&buf).Encode(body)
	}
	req := httptest.NewRequest(method, path, &buf)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp tokenTestResp
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, resp
}

func createToken(t *testing.T, r http.Handler, uid uint64, body map[string]any) (string, uint64) {
	t.Helper()
	code, resp := doTokenReq(t, r, http.MethodPost, "/api/tokens",
		map[string]string{"X-Finance-UID": strconv.FormatUint(uid, 10)}, body)
	if code != http.StatusOK || resp.Code != 0 {
		t.Fatalf("create token: http=%d code=%d msg=%s", code, resp.Code, resp.Message)
	}
	var data struct {
		Token string `json:"token"`
		Item  struct {
			ID     uint64 `json:"id"`
			Prefix string `json:"prefix"`
			Scope  string `json:"scope"`
		} `json:"item"`
	}
	if err := json.Unmarshal(resp.Data, &data); err != nil {
		t.Fatalf("decode create: %v", err)
	}
	if !strings.HasPrefix(data.Token, auth.APITokenPrefix) {
		t.Fatalf("token 前缀错误: %q", data.Token)
	}
	if !strings.HasPrefix(data.Token, data.Item.Prefix) {
		t.Fatalf("prefix %q 不是 token 的前缀", data.Item.Prefix)
	}
	return data.Token, data.Item.ID
}

func TestAPITokenLifecycle(t *testing.T) {
	r, db, uid := tokenTestEnv(t)
	uidHdr := map[string]string{"X-Finance-UID": strconv.FormatUint(uid, 10)}

	// 1. 只读密钥：可读、不可写
	readTok, _ := createToken(t, r, uid, map[string]any{"name": "只读脚本", "scope": "read", "expiresInDays": 30})
	code, resp := doTokenReq(t, r, http.MethodGet, "/api/ping", map[string]string{"X-Finance-Key": readTok}, nil)
	if code != http.StatusOK {
		t.Fatalf("只读密钥读接口应 200，实际 %d %s", code, resp.Message)
	}
	var ping struct {
		UID  uint64 `json:"uid"`
		Kind string `json:"kind"`
	}
	_ = json.Unmarshal(resp.Data, &ping)
	if ping.UID != uid || ping.Kind != middleware.AuthKindAPIKey {
		t.Fatalf("密钥身份识别错误: %+v", ping)
	}
	code, resp = doTokenReq(t, r, http.MethodPost, "/api/write", map[string]string{"X-Finance-Key": readTok}, map[string]any{"x": 1})
	if code != http.StatusForbidden || resp.Code != utils.CodeForbidden {
		t.Fatalf("只读密钥写接口应 403，实际 %d code=%d", code, resp.Code)
	}

	// 2. 读写密钥：可写；但不能管理密钥
	writeTok, writeID := createToken(t, r, uid, map[string]any{"name": "记账脚本", "scope": "write"})
	code, _ = doTokenReq(t, r, http.MethodPost, "/api/write", map[string]string{"X-Finance-Key": writeTok}, map[string]any{"x": 1})
	if code != http.StatusOK {
		t.Fatalf("读写密钥写接口应 200，实际 %d", code)
	}
	code, resp = doTokenReq(t, r, http.MethodPost, "/api/tokens", map[string]string{"X-Finance-Key": writeTok}, map[string]any{"name": "续命", "scope": "write"})
	if code != http.StatusForbidden {
		t.Fatalf("外部密钥不应能创建密钥，实际 %d %s", code, resp.Message)
	}
	code, _ = doTokenReq(t, r, http.MethodGet, "/api/tokens", map[string]string{"X-Finance-Key": writeTok}, nil)
	if code != http.StatusForbidden {
		t.Fatalf("外部密钥不应能列出密钥，实际 %d", code)
	}

	// 3. 列表不回明文 / 不回 hash
	code, resp = doTokenReq(t, r, http.MethodGet, "/api/tokens", uidHdr, nil)
	if code != http.StatusOK {
		t.Fatalf("列表失败: %d", code)
	}
	raw := string(resp.Data)
	if strings.Contains(raw, writeTok) || strings.Contains(raw, "tokenHash") {
		t.Fatalf("列表泄露了密钥明文或 hash: %s", raw)
	}
	var list struct {
		List []apiTokenView `json:"list"`
	}
	_ = json.Unmarshal(resp.Data, &list)
	if len(list.List) != 2 {
		t.Fatalf("列表应有 2 条，实际 %d", len(list.List))
	}

	// 4. 吊销后立即失效
	code, _ = doTokenReq(t, r, http.MethodDelete, fmt.Sprintf("/api/tokens/%d", writeID), uidHdr, nil)
	if code != http.StatusOK {
		t.Fatalf("吊销失败: %d", code)
	}
	code, resp = doTokenReq(t, r, http.MethodGet, "/api/ping", map[string]string{"X-Finance-Key": writeTok}, nil)
	if code != http.StatusUnauthorized {
		t.Fatalf("吊销后的密钥应 401，实际 %d %s", code, resp.Message)
	}
	// 重复吊销 → 404
	code, _ = doTokenReq(t, r, http.MethodDelete, fmt.Sprintf("/api/tokens/%d", writeID), uidHdr, nil)
	if code != http.StatusNotFound {
		t.Fatalf("重复吊销应 404，实际 %d", code)
	}

	// 5. 不能撤销别人的密钥
	other := models.User{Username: "other", PasswordHash: "x", Role: models.RoleUser}
	_ = db.Create(&other).Error
	otherHdr := map[string]string{"X-Finance-UID": strconv.FormatUint(other.ID, 10)}
	var victim models.APIToken
	_ = db.Where("user_id = ?", uid).First(&victim).Error
	code, _ = doTokenReq(t, r, http.MethodDelete, fmt.Sprintf("/api/tokens/%d", victim.ID), otherHdr, nil)
	if code != http.StatusNotFound {
		t.Fatalf("跨用户吊销应 404，实际 %d", code)
	}
}

func TestAPITokenExpiredAndAdminBoundary(t *testing.T) {
	r, db, uid := tokenTestEnv(t)

	// 过期密钥：直接造一行已过期的
	raw, err := auth.NewAPIToken()
	if err != nil {
		t.Fatalf("gen: %v", err)
	}
	past := time.Now().Add(-time.Hour)
	row := models.APIToken{
		UserID: uid, Name: "过期", TokenHash: auth.APITokenHash(raw),
		Prefix: auth.APITokenPrefixOf(raw), Scope: models.APITokenScopeWrite, ExpiresAt: &past,
	}
	if err := db.Create(&row).Error; err != nil {
		t.Fatalf("create expired: %v", err)
	}
	code, resp := doTokenReq(t, r, http.MethodGet, "/api/ping", map[string]string{"X-Finance-Key": raw}, nil)
	if code != http.StatusUnauthorized || !strings.Contains(resp.Message, "过期") {
		t.Fatalf("过期密钥应 401 且提示过期，实际 %d %s", code, resp.Message)
	}

	// 管理员账号的密钥也不能进 AdminOnly 接口
	admin := models.User{Username: "boss", PasswordHash: "x", Role: models.RoleAdmin}
	_ = db.Create(&admin).Error
	adminTok, _ := createToken(t, r, admin.ID, map[string]any{"name": "管理员脚本", "scope": "write"})
	code, _ = doTokenReq(t, r, http.MethodGet, "/api/admin-only", map[string]string{"X-Finance-Key": adminTok}, nil)
	if code != http.StatusForbidden {
		t.Fatalf("外部密钥访问管理接口应 403，实际 %d", code)
	}
	// 同一个管理员用 uid 身份可以访问（对照组）
	code, _ = doTokenReq(t, r, http.MethodGet, "/api/admin-only",
		map[string]string{"X-Finance-UID": strconv.FormatUint(admin.ID, 10)}, nil)
	if code != http.StatusOK {
		t.Fatalf("管理员 uid 身份访问管理接口应 200，实际 %d", code)
	}

	// 非法/伪造密钥
	code, resp = doTokenReq(t, r, http.MethodGet, "/api/ping", map[string]string{"X-Finance-Key": "kr_not-a-real-token"}, nil)
	if code != http.StatusUnauthorized || !strings.Contains(resp.Message, "无效") {
		t.Fatalf("伪造密钥应 401，实际 %d %s", code, resp.Message)
	}
	// X-API-Key 头同样生效
	code, _ = doTokenReq(t, r, http.MethodGet, "/api/ping", map[string]string{"X-API-Key": adminTok}, nil)
	if code != http.StatusOK {
		t.Fatalf("X-API-Key 头应生效，实际 %d", code)
	}
}

func TestAPITokenCreateValidation(t *testing.T) {
	r, _, uid := tokenTestEnv(t)
	uidHdr := map[string]string{"X-Finance-UID": strconv.FormatUint(uid, 10)}

	cases := []struct {
		name string
		body map[string]any
		code int
	}{
		{"scope 非法", map[string]any{"scope": "admin"}, http.StatusBadRequest},
		{"有效期非法", map[string]any{"scope": "read", "expiresInDays": 7}, http.StatusBadRequest},
		{"备注过长", map[string]any{"name": strings.Repeat("长", 33)}, http.StatusBadRequest},
		{"默认只读", map[string]any{}, http.StatusOK},
	}
	for _, tc := range cases {
		code, resp := doTokenReq(t, r, http.MethodPost, "/api/tokens", uidHdr, tc.body)
		if code != tc.code {
			t.Errorf("%s: http=%d 期望 %d（%s）", tc.name, code, tc.code, resp.Message)
		}
	}

	// 数量上限 20
	for i := 0; i < 25; i++ {
		code, _ := doTokenReq(t, r, http.MethodPost, "/api/tokens", uidHdr, map[string]any{"name": "批量"})
		if i < 19 && code != http.StatusOK {
			t.Fatalf("第 %d 个创建失败: %d", i+1, code)
		}
		if i >= 19 && code != http.StatusBadRequest {
			t.Fatalf("超过上限后应 400，第 %d 个实际 %d", i+1, code)
		}
	}
}
