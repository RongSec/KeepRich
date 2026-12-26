package models

import "time"

const (
	// APITokenScopeRead 只读：只允许 GET/HEAD/OPTIONS。
	APITokenScopeRead = "read"
	// APITokenScopeWrite 读写：可调用记账、计划、家庭等写接口（仍不能访问 /api/admin）。
	APITokenScopeWrite = "write"
)

// APIToken 外部访问密钥（Personal Access Token）。
//
// 用途：让脚本 / 其他客户端 / 自动化在 App 之外调用本服务端（见 docs/API_EXTERNAL.md）。
//
// 红线：
//  1. 服务端只存 HMAC-SHA256 指纹（TokenHash），明文 `kr_...` 只在创建响应里返回一次，
//     此后任何接口（含管理员备份）都不会再给出明文。
//  2. TokenHash 必须进云端快照（不能 json:"-"），否则发布 / 沙箱重启后所有外部密钥全部失效；
//     API 侧用 DTO 隔离，列表 / 详情绝不回 TokenHash。
//  3. 外部密钥永不授予管理员权限：中间件按普通用户（RoleUser）写入上下文，
//     /api/admin/* 只能用登录会话访问。
type APIToken struct {
	Base
	UserID     uint64     `gorm:"index;not null" json:"userId"`
	Name       string     `gorm:"size:64;not null" json:"name"`
	TokenHash  string     `gorm:"size:64;uniqueIndex;not null" json:"tokenHash"`
	Prefix     string     `gorm:"size:16;not null" json:"prefix"`
	Scope      string     `gorm:"size:16;not null;default:read" json:"scope"`
	LastUsedAt *time.Time `json:"lastUsedAt,omitempty"`
	ExpiresAt  *time.Time `json:"expiresAt,omitempty"`
	RevokedAt  *time.Time `gorm:"index" json:"revokedAt,omitempty"`
}

// Usable 未撤销且未过期。
func (t *APIToken) Usable(now time.Time) bool {
	if t == nil || t.RevokedAt != nil {
		return false
	}
	return t.ExpiresAt == nil || t.ExpiresAt.After(now)
}
