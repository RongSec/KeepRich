package middleware

import (
	"errors"
	"net/http"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/yourname/family-finance/backend/config"
	"github.com/yourname/family-finance/backend/internal/auth"
	"github.com/yourname/family-finance/backend/internal/database"
	"github.com/yourname/family-finance/backend/internal/models"
	"github.com/yourname/family-finance/backend/internal/utils"
)

const (
	CtxUID  = "ctxUID"
	CtxRole = "ctxRole"
	CtxSID  = "ctxSID" // v0.5.0：会话标识，供 logout / 设备列表 / 撤销使用
	// CtxAuthKind 本次请求的鉴权方式：uid / jwt / apikey。
	// 外部访问密钥（apikey）不能管理密钥、也不能访问 /api/admin/*。
	CtxAuthKind = "ctxAuthKind"
)

const (
	AuthKindUID    = "uid"
	AuthKindJWT    = "jwt"
	AuthKindAPIKey = "apikey"
)

// JWT 鉴权中间件（v0.5.0）。
//
// WebSocket 端点（/ws）额外支持 ?token= 查询参数（浏览器 WebSocket 无法设置 Authorization 头）。
//
// 两条分支（DESIGN §A.5 / §8.2 Q2）：
//   - sid == "": v0.4.1 老 access，只查 users 校验 tokenVersion，不查会话表；
//     老 token 最多 15 分钟自然消失，升级期不踢人。
//   - sid != "": 查会话态 → 撤销 40111 / 闲置 40110 / tokenVersion 失效 40111 → Touch 放行。
//
// 所有失败文案全中文，绝不出现英文/异常类名/HTTP 状态码（DESIGN §7.3）。
func JWT() gin.HandlerFunc {
	return func(c *gin.Context) {
		// ── 外部访问密钥（脚本 / 第三方客户端，见 docs/API_EXTERNAL.md）──────
		// X-Finance-Key 或 X-API-Key；支持 Authorization: Bearer kr_... 兜底。
		if tryAPIKey(c) {
			return
		}
		// ── 本地优先身份（uid 即身份）──────────────────────────────
		// App 侧不再依赖 token：请求头 X-Finance-UID 就是当前用户，
		// 服务端按 uid 查库确认存在且未禁用即可。有 token 的请求（Web/管理后台）
		// 仍走下面的 JWT 校验，两条路最终写入同一套上下文（CtxUID/CtxRole）。
		// 注意：云托管网关可能自动注入 Authorization 头，因此不能以
		// 「没有 Authorization」为前提，只要带了 X-Finance-UID 就按 uid 识别。
		if tryUIDIdentity(c) {
			return
		}
		// 云托管网关会用自家 JWT 覆盖 Authorization 头（实测确认），
		// 所以自定义头 X-Finance-Token 优先 —— App 端两个头都发，谁真用谁。
		authHeader := c.GetHeader("X-Finance-Token")
		if authHeader == "" {
			authHeader = c.GetHeader("Authorization")
		}
		tokenStr := ""
		if authHeader == "" {
			// 仅对 WS 端点允许 query token，避免 token 进 URL 被日志记录的面扩大
			if strings.HasSuffix(c.Request.URL.Path, "/ws") {
				tokenStr = c.Query("token")
			}
			if tokenStr == "" {
				utils.Fail(c, http.StatusUnauthorized, utils.CodeUnauthorized, utils.MsgTokenInvalid)
				c.Abort()
				return
			}
		} else {
			trimmed := strings.TrimSpace(authHeader)
			if len(trimmed) >= 7 && strings.EqualFold(trimmed[:7], "Bearer ") {
				tokenStr = strings.TrimSpace(trimmed[7:])
			} else {
				tokenStr = trimmed
			}
			if tokenStr == "" {
				utils.Fail(c, http.StatusUnauthorized, utils.CodeUnauthorized, utils.MsgTokenInvalid)
				c.Abort()
				return
			}
		}
		claims, err := utils.ParseToken(tokenStr, config.C.JWT.AccessSecret)
		if err != nil || claims.TokenType != utils.TokenTypeAccess {
			utils.Fail(c, http.StatusUnauthorized, utils.CodeUnauthorized, utils.MsgTokenInvalid)
			c.Abort()
			return
		}

		if claims.SessionID == "" {
			// legacy：老客户端 access，保持 v0.4.1 语义（不查会话表、不轮换）
			if database.DB != nil {
				var u models.User
				if err := database.DB.First(&u, claims.UID).Error; err != nil {
					utils.Fail(c, http.StatusUnauthorized, utils.CodeUnauthorized, utils.MsgTokenInvalid)
					c.Abort()
					return
				}
				if u.Disabled {
					utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, utils.MsgAccountDisabled)
					c.Abort()
					return
				}
				if u.TokenVersion != claims.TokenVersion {
					utils.Fail(c, http.StatusUnauthorized, utils.CodeSessionRevoked, utils.MsgSessionRevoked)
					c.Abort()
					return
				}
			}
		} else {
			st := auth.R().Get(claims.SessionID)
			if !st.Found || st.Revoked {
				utils.Fail(c, http.StatusUnauthorized, utils.CodeSessionRevoked, utils.MsgSessionRevoked)
				c.Abort()
				return
			}
			if st.Idle {
				// 24h 严格 0 容差：判闲置的同时撤销，避免同一会话反复触发
				auth.Sessions().Revoke(claims.SessionID, auth.ReasonIdle)
				utils.Fail(c, http.StatusUnauthorized, utils.CodeSessionIdle, utils.MsgSessionIdle)
				c.Abort()
				return
			}
			if st.TokenVersion != claims.TokenVersion {
				utils.Fail(c, http.StatusUnauthorized, utils.CodeSessionRevoked, utils.MsgSessionRevoked)
				c.Abort()
				return
			}
			// 活跃续期只改内存，60s 合并刷盘，绝不每请求写库（F8）
			auth.R().Touch(claims.SessionID)
		}

		c.Set(CtxUID, claims.UID)
		c.Set(CtxRole, claims.Role)
		c.Set(CtxSID, claims.SessionID)
		c.Set(CtxAuthKind, AuthKindJWT)
		c.Next()
	}
}

// tryAPIKey 以外部访问密钥识别身份。
//
// 读取顺序：X-Finance-Key → X-API-Key → Authorization: Bearer kr_...。
// （云托管网关会用自家 JWT 覆盖 Authorization，所以自定义头优先。）
// 只读密钥禁止非 GET/HEAD/OPTIONS 请求；外部密钥一律按普通用户授权，
// 即使所属账号是管理员也不能访问 /api/admin/*。
// 返回 true 表示已处理（成功放行或已写 401/403 并 abort）。
func tryAPIKey(c *gin.Context) bool {
	raw := strings.TrimSpace(c.GetHeader("X-Finance-Key"))
	if raw == "" {
		raw = strings.TrimSpace(c.GetHeader("X-API-Key"))
	}
	if raw == "" {
		if h := strings.TrimSpace(c.GetHeader("Authorization")); strings.HasPrefix(h, "Bearer kr_") {
			raw = strings.TrimSpace(h[len("Bearer "):])
		}
	}
	if raw == "" {
		return false
	}
	tok, u, err := auth.ValidateAPIToken(raw)
	if err != nil {
		switch {
		case errors.Is(err, auth.ErrUserDisabled):
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, utils.MsgAccountDisabled)
		case errors.Is(err, auth.ErrAPITokenExpired):
			utils.Fail(c, http.StatusUnauthorized, utils.CodeUnauthorized, "外部访问密钥已过期，请重新生成")
		default:
			utils.Fail(c, http.StatusUnauthorized, utils.CodeUnauthorized, "外部访问密钥无效或已撤销")
		}
		c.Abort()
		return true
	}
	if tok.Scope != models.APITokenScopeWrite {
		switch c.Request.Method {
		case http.MethodGet, http.MethodHead, http.MethodOptions:
		default:
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, "该密钥为只读，不能执行写入操作")
			c.Abort()
			return true
		}
	}
	c.Set(CtxUID, u.ID)
	// 外部密钥永不授予管理员权限：/api/admin/* 只能用登录会话访问。
	c.Set(CtxRole, models.RoleUser)
	c.Set(CtxSID, "")
	c.Set(CtxAuthKind, AuthKindAPIKey)
	c.Next()
	return true
}

// tryUIDIdentity 以 X-Finance-UID 识别身份。
// 返回 true 表示已处理（成功则放行，失败已写 401/403 并 abort），调用方直接 return。
func tryUIDIdentity(c *gin.Context) bool {
	raw := strings.TrimSpace(c.GetHeader("X-Finance-UID"))
	if raw == "" {
		// 浏览器 WebSocket 不能带自定义头：仅 /ws 允许 ?uid= 查询参数
		if strings.HasSuffix(c.Request.URL.Path, "/ws") {
			raw = strings.TrimSpace(c.Query("uid"))
		}
	}
	if raw == "" {
		return false
	}
	uid, err := strconv.ParseUint(raw, 10, 64)
	if err != nil || uid == 0 {
		return false
	}
	if database.DB == nil {
		return false
	}
	var u models.User
	if err := database.DB.First(&u, uid).Error; err != nil {
		utils.Fail(c, http.StatusUnauthorized, utils.CodeUnauthorized, utils.MsgTokenInvalid)
		c.Abort()
		return true
	}
	if u.Disabled {
		utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, utils.MsgAccountDisabled)
		c.Abort()
		return true
	}
	c.Set(CtxUID, u.ID)
	c.Set(CtxRole, u.Role)
	c.Set(CtxSID, "")
	c.Set(CtxAuthKind, AuthKindUID)
	c.Next()
	return true
}

// MustAuthKind 返回本次请求的鉴权方式；旧调用方/测试可能为空串。
func MustAuthKind(c *gin.Context) string {
	v, _ := c.Get(CtxAuthKind)
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}

func MustUID(c *gin.Context) uint64 {
	v, _ := c.Get(CtxUID)
	if uid, ok := v.(uint64); ok {
		return uid
	}
	return 0
}

func MustRole(c *gin.Context) string {
	v, _ := c.Get(CtxRole)
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}

// MustSID 当前请求的会话标识；老客户端为空串。
func MustSID(c *gin.Context) string {
	v, _ := c.Get(CtxSID)
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}

// AdminOnly 仅系统管理员（普通用户调 admin 邀请码接口在这里 403）。
func AdminOnly() gin.HandlerFunc {
	return func(c *gin.Context) {
		if MustRole(c) != models.RoleAdmin {
			utils.Fail(c, http.StatusForbidden, utils.CodeForbidden, utils.MsgNoPermission)
			c.Abort()
			return
		}
		c.Next()
	}
}
