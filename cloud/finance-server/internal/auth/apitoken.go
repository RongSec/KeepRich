package auth

import (
	"errors"
	"strings"
	"sync"
	"time"

	"github.com/yourname/family-finance/backend/internal/database"
	"github.com/yourname/family-finance/backend/internal/models"
)

// APITokenPrefix 外部访问密钥明文前缀。不是 JWT，过不了 JWT 验签；
// 中间件只在 X-Finance-Key / X-API-Key（或 Authorization: Bearer kr_...）里识别它。
const APITokenPrefix = "kr_"

// ErrAPITokenInvalid 密钥无效 / 已撤销 / 所属账号不存在。
var ErrAPITokenInvalid = errors.New("api token invalid")

// ErrAPITokenExpired 密钥已过期。
var ErrAPITokenExpired = errors.New("api token expired")

// NewAPIToken 生成外部访问密钥明文：32 字节随机数 → `kr_` + 43 字符 base64url。
// 明文只在创建响应里返回一次，服务端只落 APITokenHash 指纹。
func NewAPIToken() (string, error) {
	s, err := randomString(32)
	if err != nil {
		return "", err
	}
	return APITokenPrefix + s, nil
}

// APITokenHash 返回密钥的 HMAC-SHA256 指纹（与设备凭据同口径，密钥用 accessSecret）。
func APITokenHash(raw string) string {
	access, _, _, _ := jwtSecrets()
	return HmacHex(access, raw)
}

// APITokenPrefixOf 返回可展示的前缀（`kr_` + 前 8 位随机串），用于在列表里辨认。
func APITokenPrefixOf(raw string) string {
	if len(raw) > 11 {
		return raw[:11]
	}
	return raw
}

// ValidateAPIToken 校验外部访问密钥明文。
// 只接受未撤销、未过期且所属账号未停用的密钥；成功时异步节流更新 last_used_at。
func ValidateAPIToken(raw string) (*models.APIToken, *models.User, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" || !strings.HasPrefix(raw, APITokenPrefix) || database.DB == nil {
		return nil, nil, ErrAPITokenInvalid
	}
	var tok models.APIToken
	if err := database.DB.Where("token_hash = ?", APITokenHash(raw)).First(&tok).Error; err != nil {
		return nil, nil, ErrAPITokenInvalid
	}
	now := time.Now()
	if tok.RevokedAt != nil {
		return nil, nil, ErrAPITokenInvalid
	}
	if tok.ExpiresAt != nil && !tok.ExpiresAt.After(now) {
		return nil, nil, ErrAPITokenExpired
	}
	var u models.User
	if err := database.DB.First(&u, tok.UserID).Error; err != nil {
		return nil, nil, ErrAPITokenInvalid
	}
	if u.Disabled {
		return nil, nil, ErrUserDisabled
	}
	touchAPIToken(&tok, now)
	return &tok, &u, nil
}

var (
	apiTokenTouchMu sync.Mutex
	apiTokenTouchAt = map[uint64]time.Time{}
)

// touchAPIToken 每个密钥最多每分钟写一次 last_used_at，避免每个 GET 都写库。
func touchAPIToken(tok *models.APIToken, now time.Time) {
	apiTokenTouchMu.Lock()
	if last, ok := apiTokenTouchAt[tok.ID]; ok && now.Sub(last) < time.Minute {
		apiTokenTouchMu.Unlock()
		return
	}
	apiTokenTouchAt[tok.ID] = now
	apiTokenTouchMu.Unlock()
	_ = database.DB.Model(&models.APIToken{}).Where("id = ?", tok.ID).Update("last_used_at", now).Error
}
