package main

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func newTestApp() (*application, http.Handler) {
	cfg := config{Port: "0", Environment: "test"}
	logger := slog.New(slog.NewJSONHandler(io.Discard, nil))
	app := newApplication(cfg, logger)
	return app, app.routes()
}

func doRequest(t *testing.T, h http.Handler, method, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != "" {
		reader = strings.NewReader(body)
	}
	req := httptest.NewRequest(method, path, reader)
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestHealthAndReady(t *testing.T) {
	_, h := newTestApp()
	if rec := doRequest(t, h, http.MethodGet, "/healthz", ""); rec.Code != http.StatusOK {
		t.Fatalf("healthz: got %d, want 200", rec.Code)
	}
	if rec := doRequest(t, h, http.MethodGet, "/readyz", ""); rec.Code != http.StatusOK {
		t.Fatalf("readyz: got %d, want 200", rec.Code)
	}
}

func TestLandingPage(t *testing.T) {
	_, h := newTestApp()
	rec := doRequest(t, h, http.MethodGet, "/", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("index: got %d, want 200", rec.Code)
	}
	body := rec.Body.String()
	if !strings.Contains(body, "AuroraOps") {
		t.Fatalf("landing page does not contain AuroraOps")
	}
	if got := rec.Header().Get("X-Content-Type-Options"); got != "nosniff" {
		t.Fatalf("missing security header, got %q", got)
	}
}

func TestStatusEndpoint(t *testing.T) {
	_, h := newTestApp()
	rec := doRequest(t, h, http.MethodGet, "/api/v1/status", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status: got %d, want 200", rec.Code)
	}
	var payload map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &payload); err != nil {
		t.Fatalf("invalid JSON: %v", err)
	}
	if payload["service"] != "auroraops-api" {
		t.Fatalf("unexpected service: %v", payload["service"])
	}
	fault, ok := payload["fault"].(map[string]any)
	if !ok || fault["mode"] != "none" {
		t.Fatalf("unexpected fault payload: %v", payload["fault"])
	}
}

func TestTaskCRUD(t *testing.T) {
	_, h := newTestApp()

	// Seeded tasks.
	rec := doRequest(t, h, http.MethodGet, "/api/v1/tasks", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("list: got %d", rec.Code)
	}
	var list struct {
		Items []task `json:"items"`
		Count int    `json:"count"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &list); err != nil {
		t.Fatalf("decode list: %v", err)
	}
	if list.Count < 3 {
		t.Fatalf("expected seeded tasks, got %d", list.Count)
	}

	// Create.
	rec = doRequest(t, h, http.MethodPost, "/api/v1/tasks", `{"title":"  Write postmortem  "}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create: got %d body=%s", rec.Code, rec.Body.String())
	}
	var created task
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil {
		t.Fatalf("decode created: %v", err)
	}
	if created.Title != "Write postmortem" || created.ID == "" {
		t.Fatalf("unexpected created task: %+v", created)
	}
	if loc := rec.Header().Get("Location"); loc != "/api/v1/tasks/"+created.ID {
		t.Fatalf("unexpected Location header: %q", loc)
	}

	// Patch.
	rec = doRequest(t, h, http.MethodPatch, "/api/v1/tasks/"+created.ID, `{"done":true}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("patch: got %d body=%s", rec.Code, rec.Body.String())
	}
	var patched task
	if err := json.Unmarshal(rec.Body.Bytes(), &patched); err != nil {
		t.Fatalf("decode patched: %v", err)
	}
	if !patched.Done {
		t.Fatalf("expected task to be done")
	}

	// Get.
	rec = doRequest(t, h, http.MethodGet, "/api/v1/tasks/"+created.ID, "")
	if rec.Code != http.StatusOK {
		t.Fatalf("get: got %d", rec.Code)
	}

	// Delete.
	rec = doRequest(t, h, http.MethodDelete, "/api/v1/tasks/"+created.ID, "")
	if rec.Code != http.StatusNoContent {
		t.Fatalf("delete: got %d", rec.Code)
	}
	rec = doRequest(t, h, http.MethodGet, "/api/v1/tasks/"+created.ID, "")
	if rec.Code != http.StatusNotFound {
		t.Fatalf("get deleted: got %d, want 404", rec.Code)
	}
}

func TestTaskValidation(t *testing.T) {
	_, h := newTestApp()
	cases := []struct {
		name string
		body string
	}{
		{"empty", `{}`},
		{"blank title", `{"title":"   "}`},
		{"too long", `{"title":"` + strings.Repeat("a", 121) + `"}`},
		{"unknown field", `{"title":"ok","priority":1}`},
		{"invalid json", `{`},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := doRequest(t, h, http.MethodPost, "/api/v1/tasks", tc.body)
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("got %d, want 400 (body=%s)", rec.Code, rec.Body.String())
			}
		})
	}
}

func TestFaultInjectionErrorAndRecovery(t *testing.T) {
	_, h := newTestApp()

	rec := doRequest(t, h, http.MethodPost, "/api/v1/demo/fault", `{"mode":"error","duration_seconds":30}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("set fault: got %d body=%s", rec.Code, rec.Body.String())
	}

	rec = doRequest(t, h, http.MethodGet, "/api/v1/tasks", "")
	if rec.Code != http.StatusServiceUnavailable {
		t.Fatalf("expected 503 during error fault, got %d", rec.Code)
	}

	// Status endpoint must stay available and expose the active fault.
	rec = doRequest(t, h, http.MethodGet, "/api/v1/status", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("status during fault: got %d", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), `"mode":"error"`) {
		t.Fatalf("status does not show active fault: %s", rec.Body.String())
	}

	rec = doRequest(t, h, http.MethodPost, "/api/v1/demo/fault", `{"mode":"none"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("clear fault: got %d", rec.Code)
	}
	rec = doRequest(t, h, http.MethodGet, "/api/v1/tasks", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("expected recovery after clear, got %d", rec.Code)
	}
}

func TestFaultInjectionLatency(t *testing.T) {
	_, h := newTestApp()
	rec := doRequest(t, h, http.MethodPost, "/api/v1/demo/fault", `{"mode":"latency","duration_seconds":10,"latency_ms":120}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("set latency fault: got %d", rec.Code)
	}
	start := time.Now()
	rec = doRequest(t, h, http.MethodGet, "/api/v1/tasks", "")
	elapsed := time.Since(start)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 during latency fault, got %d", rec.Code)
	}
	if elapsed < 100*time.Millisecond {
		t.Fatalf("expected injected latency, elapsed=%v", elapsed)
	}
}

func TestFaultRejectsInvalidMode(t *testing.T) {
	_, h := newTestApp()
	rec := doRequest(t, h, http.MethodPost, "/api/v1/demo/fault", `{"mode":"boom"}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("got %d, want 400", rec.Code)
	}
}

func TestMetricsExposition(t *testing.T) {
	_, h := newTestApp()
	doRequest(t, h, http.MethodGet, "/api/v1/tasks", "")
	rec := doRequest(t, h, http.MethodGet, "/metrics", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("metrics: got %d", rec.Code)
	}
	body := rec.Body.String()
	for _, want := range []string{
		"aurora_http_requests_total",
		"aurora_http_request_duration_seconds_bucket",
		"aurora_build_info",
		"aurora_tasks",
		"aurora_demo_fault_active",
	} {
		if !bytes.Contains([]byte(body), []byte(want)) {
			t.Fatalf("metrics output missing %q", want)
		}
	}
}

func TestTaskStoreCapsStoredTasks(t *testing.T) {
	store := newTaskStore()
	for i := 0; i < maxStoredTasks+25; i++ {
		store.create("synthetic load")
	}
	if got := store.count(); got != maxStoredTasks {
		t.Fatalf("expected store to cap at %d tasks, got %d", maxStoredTasks, got)
	}
	if got := len(store.list()); got != maxStoredTasks {
		t.Fatalf("expected list length %d, got %d", maxStoredTasks, got)
	}
	if _, ok := store.get("1"); ok {
		t.Fatalf("expected the oldest task to be evicted")
	}
}

func TestConcurrentTaskCreation(t *testing.T) {
	app, _ := newTestApp()
	done := make(chan struct{})
	for i := 0; i < 20; i++ {
		go func(n int) {
			defer func() { done <- struct{}{} }()
			app.tasks.create("task")
		}(i)
	}
	for i := 0; i < 20; i++ {
		<-done
	}
	if got := app.tasks.count(); got != 23 {
		t.Fatalf("expected 23 tasks, got %d", got)
	}
}
