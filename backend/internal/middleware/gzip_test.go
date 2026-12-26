package middleware

import (
	"compress/gzip"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

func gzipTestEngine() *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(Gzip())
	r.GET("/api/data", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{
			"code":    0,
			"message": "ok",
			"data": gin.H{
				"items": []string{strings.Repeat("财务数据", 40), strings.Repeat("账单", 60)},
			},
		})
	})
	r.GET("/api/text", func(c *gin.Context) {
		c.String(http.StatusOK, strings.Repeat("hello gzip ", 50))
	})
	return r
}

// 客户端带 Accept-Encoding: gzip → 响应应被压缩，解压后内容完整。
func TestGzipCompressesJSON(t *testing.T) {
	r := gzipTestEngine()
	req := httptest.NewRequest(http.MethodGet, "/api/data", nil)
	req.Header.Set("Accept-Encoding", "gzip, deflate")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if got := w.Header().Get("Content-Encoding"); got != "gzip" {
		t.Fatalf("Content-Encoding = %q, want gzip", got)
	}
	if !strings.Contains(w.Header().Get("Vary"), "Accept-Encoding") {
		t.Fatalf("Vary = %q, want contains Accept-Encoding", w.Header().Get("Vary"))
	}
	zr, err := gzip.NewReader(w.Body)
	if err != nil {
		t.Fatalf("gzip.NewReader: %v", err)
	}
	defer zr.Close()
	raw, err := io.ReadAll(zr)
	if err != nil {
		t.Fatalf("read gzip body: %v", err)
	}
	var out struct {
		Code int `json:"code"`
		Data struct {
			Items []string `json:"items"`
		} `json:"data"`
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatalf("unmarshal: %v; raw=%q", err, raw)
	}
	if out.Code != 0 || len(out.Data.Items) != 2 {
		t.Fatalf("decoded payload mismatch: %+v", out)
	}
	if w.Body.Len() >= len(raw) {
		t.Fatalf("compressed body (%d) should be smaller than raw (%d)", w.Body.Len(), len(raw))
	}
}

// 不带 Accept-Encoding → 原样明文返回，不压缩。
func TestGzipSkippedWithoutHeader(t *testing.T) {
	r := gzipTestEngine()
	req := httptest.NewRequest(http.MethodGet, "/api/data", nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if got := w.Header().Get("Content-Encoding"); got != "" {
		t.Fatalf("Content-Encoding = %q, want empty", got)
	}
	var out map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
		t.Fatalf("plain body should be JSON: %v", err)
	}
}

// text/plain 文本同样压缩。
func TestGzipCompressesText(t *testing.T) {
	r := gzipTestEngine()
	req := httptest.NewRequest(http.MethodGet, "/api/text", nil)
	req.Header.Set("Accept-Encoding", "gzip")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	if got := w.Header().Get("Content-Encoding"); got != "gzip" {
		t.Fatalf("Content-Encoding = %q, want gzip", got)
	}
	zr, err := gzip.NewReader(w.Body)
	if err != nil {
		t.Fatalf("gzip.NewReader: %v", err)
	}
	defer zr.Close()
	raw, _ := io.ReadAll(zr)
	if string(raw) != strings.Repeat("hello gzip ", 50) {
		t.Fatalf("decoded text mismatch: %q", raw)
	}
}