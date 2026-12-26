package middleware

import (
	"compress/gzip"
	"io"
	"net/http"
	"strings"
	"sync"

	"github.com/gin-gonic/gin"
)

// gzip 响应压缩：客户端带 Accept-Encoding: gzip 时，把 /api 下的 JSON / 文本
// 响应压缩后再发（/overview、/transactions、/future、/plan 等 JSON 通常能降
// 60%~80%），移动网络下直接缩短首屏与切页的下载等待。
//
// 跳过：/api/app/download（APK 二进制代理）、/ws（WebSocket 升级）、
// text/event-stream（流式响应）、HEAD 请求。
//
// 客户端零改动：dart:io HttpClient 默认带 Accept-Encoding: gzip 并自动解压。
func Gzip() gin.HandlerFunc {
	return func(c *gin.Context) {
		if c.Request.Method == http.MethodHead ||
			!strings.Contains(c.GetHeader("Accept-Encoding"), "gzip") ||
			strings.HasPrefix(c.Request.URL.Path, "/api/app/download") ||
			strings.HasSuffix(c.Request.URL.Path, "/ws") ||
			c.GetHeader("Upgrade") != "" {
			c.Next()
			return
		}
		gw := &gzipWriter{ResponseWriter: c.Writer}
		c.Writer = gw
		c.Next()
		gw.close()
	}
}

var gzPool = sync.Pool{New: func() any { return gzip.NewWriter(io.Discard) }}

type gzipWriter struct {
	gin.ResponseWriter
	gz     *gzip.Writer
	active bool
}

func (g *gzipWriter) compressible() bool {
	if g.active {
		return true
	}
	if g.Written() {
		// 头已经发出去了，不能再补 Content-Encoding
		return false
	}
	ct := strings.ToLower(g.Header().Get("Content-Type"))
	if strings.Contains(ct, "text/event-stream") {
		return false
	}
	return strings.Contains(ct, "application/json") ||
		strings.HasPrefix(ct, "text/") ||
		strings.Contains(ct, "javascript") ||
		strings.Contains(ct, "xml")
}

func (g *gzipWriter) start() {
	if g.active {
		return
	}
	g.active = true
	h := g.Header()
	h.Set("Content-Encoding", "gzip")
	h.Add("Vary", "Accept-Encoding")
	h.Del("Content-Length")
	gz := gzPool.Get().(*gzip.Writer)
	gz.Reset(g.ResponseWriter)
	g.gz = gz
}

// WriteHeader 只记录状态码，真正发射交给 WriteHeaderNow / Write 时按 Content-Type 决定。
func (g *gzipWriter) WriteHeader(code int) {
	g.ResponseWriter.WriteHeader(code)
}

func (g *gzipWriter) WriteHeaderNow() {
	if !g.active && g.compressible() {
		g.start()
	}
	g.ResponseWriter.WriteHeaderNow()
}

func (g *gzipWriter) Write(b []byte) (int, error) {
	if !g.compressible() {
		return g.ResponseWriter.Write(b)
	}
	g.start()
	g.ResponseWriter.WriteHeaderNow()
	return g.gz.Write(b)
}

func (g *gzipWriter) WriteString(s string) (int, error) {
	if !g.compressible() {
		return g.ResponseWriter.WriteString(s)
	}
	g.start()
	g.ResponseWriter.WriteHeaderNow()
	return g.gz.Write([]byte(s))
}

// Unwrap 供 http.ResponseController 等使用（Go 1.20+）。
func (g *gzipWriter) Unwrap() http.ResponseWriter {
	return g.ResponseWriter
}

func (g *gzipWriter) close() {
	if g.gz == nil {
		return
	}
	_ = g.gz.Close()
	gzPool.Put(g.gz)
	g.gz = nil
}