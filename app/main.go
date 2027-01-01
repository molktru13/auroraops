package main

import (
	"context"
	"embed"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
	"unicode/utf8"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/collectors"
	"github.com/prometheus/client_golang/prometheus/promhttp"
)

//go:embed web/index.html
var webFS embed.FS

var (
	version = "dev"
	commit  = "unknown"
)

const (
	faultNone    = "none"
	faultLatency = "latency"
	faultError   = "error"

	defaultFaultDuration = 90 * time.Second
	maxFaultDuration     = 5 * time.Minute
	defaultLatencyMS     = 800
	maxLatencyMS         = 3000
)

type config struct {
	Port        string
	Environment string
}

func loadConfig() config {
	return config{
		Port:        envOr("PORT", "8080"),
		Environment: envOr("APP_ENVIRONMENT", "local"),
	}
}

func envOr(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

// ---------------------------------------------------------------------------
// Metrics (RED + runtime)
// ---------------------------------------------------------------------------

type appMetrics struct {
	registry    *prometheus.Registry
	requests    *prometheus.CounterVec
	duration    *prometheus.HistogramVec
	inFlight    prometheus.Gauge
	buildInfo   *prometheus.GaugeVec
	tasks       prometheus.Gauge
	faultActive *prometheus.GaugeVec
}

func newAppMetrics() *appMetrics {
	reg := prometheus.NewRegistry()
	m := &appMetrics{
		registry: reg,
		requests: prometheus.NewCounterVec(prometheus.CounterOpts{
			Name: "aurora_http_requests_total",
			Help: "Total HTTP requests processed by the AuroraOps API.",
		}, []string{"method", "route", "status"}),
		duration: prometheus.NewHistogramVec(prometheus.HistogramOpts{
			Name:    "aurora_http_request_duration_seconds",
			Help:    "HTTP request latency in seconds.",
			Buckets: []float64{0.005, 0.01, 0.025, 0.05, 0.1, 0.2, 0.3, 0.5, 0.75, 1, 1.5, 2, 5},
		}, []string{"method", "route"}),
		inFlight: prometheus.NewGauge(prometheus.GaugeOpts{
			Name: "aurora_http_in_flight_requests",
			Help: "Number of HTTP requests currently being served.",
		}),
		buildInfo: prometheus.NewGaugeVec(prometheus.GaugeOpts{
			Name: "aurora_build_info",
			Help: "Build information exposed as labels with value 1.",
		}, []string{"version", "commit", "go_version"}),
		tasks: prometheus.NewGauge(prometheus.GaugeOpts{
			Name: "aurora_tasks",
			Help: "Current number of tasks stored in memory.",
		}),
		faultActive: prometheus.NewGaugeVec(prometheus.GaugeOpts{
			Name: "aurora_demo_fault_active",
			Help: "Whether a demo fault mode is currently active (1) or not (0).",
		}, []string{"mode"}),
	}

	reg.MustRegister(
		collectors.NewGoCollector(),
		collectors.NewProcessCollector(collectors.ProcessCollectorOpts{}),
		m.requests,
		m.duration,
		m.inFlight,
		m.buildInfo,
		m.tasks,
		m.faultActive,
	)
	m.buildInfo.WithLabelValues(version, commit, runtime.Version()).Set(1)
	m.faultActive.WithLabelValues(faultLatency).Set(0)
	m.faultActive.WithLabelValues(faultError).Set(0)
	return m
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (r *statusRecorder) WriteHeader(code int) {
	r.status = code
	r.ResponseWriter.WriteHeader(code)
}

func (r *statusRecorder) Write(b []byte) (int, error) {
	if r.status == 0 {
		r.status = http.StatusOK
	}
	return r.ResponseWriter.Write(b)
}

func (m *appMetrics) wrap(route string, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		m.inFlight.Inc()
		defer m.inFlight.Dec()

		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next(rec, r)
		m.requests.WithLabelValues(r.Method, route, strconv.Itoa(rec.status)).Inc()
		m.duration.WithLabelValues(r.Method, route).Observe(time.Since(start).Seconds())
	}
}

// ---------------------------------------------------------------------------
// Demo fault injection
// ---------------------------------------------------------------------------

type faultSnapshot struct {
	Mode      string
	Until     time.Time
	LatencyMS int
}

func (s faultSnapshot) Active() bool {
	return s.Mode != faultNone && time.Now().Before(s.Until)
}

type faultState struct {
	mu        sync.Mutex
	mode      string
	until     time.Time
	latencyMS int
	metrics   *appMetrics
}

func newFaultState(m *appMetrics) *faultState {
	return &faultState{mode: faultNone, metrics: m}
}

func (f *faultState) setMetricsLocked() {
	f.metrics.faultActive.WithLabelValues(faultLatency).Set(0)
	f.metrics.faultActive.WithLabelValues(faultError).Set(0)
	switch f.mode {
	case faultLatency:
		f.metrics.faultActive.WithLabelValues(faultLatency).Set(1)
	case faultError:
		f.metrics.faultActive.WithLabelValues(faultError).Set(1)
	}
}

func (f *faultState) set(mode string, duration time.Duration, latencyMS int) faultSnapshot {
	f.mu.Lock()
	defer f.mu.Unlock()

	if mode == faultNone {
		f.mode = faultNone
		f.until = time.Time{}
		f.latencyMS = 0
	} else {
		if duration <= 0 {
			duration = defaultFaultDuration
		}
		if duration > maxFaultDuration {
			duration = maxFaultDuration
		}
		if latencyMS <= 0 {
			latencyMS = defaultLatencyMS
		}
		if latencyMS > maxLatencyMS {
			latencyMS = maxLatencyMS
		}
		f.mode = mode
		f.until = time.Now().Add(duration)
		f.latencyMS = latencyMS
	}
	f.setMetricsLocked()
	return faultSnapshot{Mode: f.mode, Until: f.until, LatencyMS: f.latencyMS}
}

func (f *faultState) snapshot() faultSnapshot {
	f.mu.Lock()
	defer f.mu.Unlock()

	if f.mode != faultNone && !time.Now().Before(f.until) {
		f.mode = faultNone
		f.until = time.Time{}
		f.latencyMS = 0
		f.setMetricsLocked()
	}
	return faultSnapshot{Mode: f.mode, Until: f.until, LatencyMS: f.latencyMS}
}

func (f *faultState) protect(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		snap := f.snapshot()
		if !snap.Active() {
			next(w, r)
			return
		}

		switch snap.Mode {
		case faultError:
			writeJSON(w, http.StatusServiceUnavailable, map[string]string{
				"error": "demo fault injection active",
				"mode":  faultError,
			})
		case faultLatency:
			timer := time.NewTimer(time.Duration(snap.LatencyMS) * time.Millisecond)
			defer timer.Stop()
			select {
			case <-timer.C:
				next(w, r)
			case <-r.Context().Done():
				writeJSON(w, http.StatusRequestTimeout, map[string]string{"error": "request cancelled"})
			}
		default:
			next(w, r)
		}
	}
}

// ---------------------------------------------------------------------------
// In-memory task store
// ---------------------------------------------------------------------------

type task struct {
	ID        string    `json:"id"`
	Title     string    `json:"title"`
	Done      bool      `json:"done"`
	CreatedAt time.Time `json:"created_at"`
}

// maxStoredTasks bounds the in-memory store so synthetic load can never grow
// the demo API's heap without limit.
const maxStoredTasks = 200

type taskStore struct {
	mu     sync.RWMutex
	tasks  map[string]*task
	order  []string
	nextID int64
}

func newTaskStore() *taskStore {
	s := &taskStore{tasks: make(map[string]*task)}
	s.create("Validate SLO dashboards in Grafana")
	s.create("Review the latest Argo CD sync")
	s.create("Rotate the demo pull token before March")
	return s
}

func (s *taskStore) create(title string) task {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.tasks) >= maxStoredTasks && len(s.order) > 0 {
		oldest := s.order[0]
		delete(s.tasks, oldest)
		s.order = s.order[1:]
	}
	s.nextID++
	id := strconv.FormatInt(s.nextID, 10)
	t := &task{ID: id, Title: title, CreatedAt: time.Now().UTC()}
	s.tasks[id] = t
	s.order = append(s.order, id)
	return *t
}

func (s *taskStore) list() []task {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]task, 0, len(s.order))
	for _, id := range s.order {
		if t, ok := s.tasks[id]; ok {
			out = append(out, *t)
		}
	}
	return out
}

func (s *taskStore) get(id string) (task, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	t, ok := s.tasks[id]
	if !ok {
		return task{}, false
	}
	return *t, true
}

func (s *taskStore) update(id string, title *string, done *bool) (task, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	t, ok := s.tasks[id]
	if !ok {
		return task{}, false
	}
	if title != nil {
		t.Title = *title
	}
	if done != nil {
		t.Done = *done
	}
	return *t, true
}

func (s *taskStore) delete(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tasks[id]; !ok {
		return false
	}
	delete(s.tasks, id)
	for i, existing := range s.order {
		if existing == id {
			s.order = append(s.order[:i], s.order[i+1:]...)
			break
		}
	}
	return true
}

func (s *taskStore) count() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return len(s.tasks)
}

// ---------------------------------------------------------------------------
// Application
// ---------------------------------------------------------------------------

type application struct {
	cfg       config
	logger    *slog.Logger
	metrics   *appMetrics
	tasks     *taskStore
	fault     *faultState
	startedAt time.Time
	ready     atomic.Bool
	hostname  string
}

func newApplication(cfg config, logger *slog.Logger) *application {
	if logger == nil {
		logger = slog.New(slog.NewJSONHandler(os.Stdout, nil))
	}
	m := newAppMetrics()
	hostname, err := os.Hostname()
	if err != nil {
		hostname = "unknown"
	}
	app := &application{
		cfg:       cfg,
		logger:    logger,
		metrics:   m,
		tasks:     newTaskStore(),
		fault:     newFaultState(m),
		startedAt: time.Now().UTC(),
		hostname:  hostname,
	}
	app.ready.Store(true)
	app.metrics.tasks.Set(float64(app.tasks.count()))
	return app
}

func (a *application) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", a.handleHealth)
	mux.HandleFunc("GET /readyz", a.handleReady)
	mux.Handle("GET /metrics", promhttp.HandlerFor(a.metrics.registry, promhttp.HandlerOpts{EnableOpenMetrics: true}))
	mux.HandleFunc("GET /favicon.ico", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) })
	mux.HandleFunc("GET /", a.metrics.wrap("page", a.handleIndex))

	mux.HandleFunc("GET /api/v1/status", a.metrics.wrap("status", a.handleStatus))
	mux.HandleFunc("POST /api/v1/demo/fault", a.metrics.wrap("demo_fault", a.handleDemoFault))
	mux.HandleFunc("GET /api/v1/demo/fault", a.metrics.wrap("demo_fault", a.handleDemoFaultStatus))

	protected := func(route string, h http.HandlerFunc) http.HandlerFunc {
		return a.metrics.wrap(route, a.fault.protect(h))
	}
	mux.HandleFunc("GET /api/v1/tasks", protected("tasks", a.handleListTasks))
	mux.HandleFunc("POST /api/v1/tasks", protected("tasks", a.handleCreateTask))
	mux.HandleFunc("GET /api/v1/tasks/{id}", protected("task_item", a.handleGetTask))
	mux.HandleFunc("PATCH /api/v1/tasks/{id}", protected("task_item", a.handlePatchTask))
	mux.HandleFunc("DELETE /api/v1/tasks/{id}", protected("task_item", a.handleDeleteTask))

	return a.securityHeaders(a.accessLog(mux))
}

func (a *application) securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Referrer-Policy", "strict-origin-when-cross-origin")
		h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		h.Set("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'")
		next.ServeHTTP(w, r)
	})
}

func (a *application) accessLog(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/healthz" || r.URL.Path == "/readyz" || r.URL.Path == "/metrics" {
			next.ServeHTTP(w, r)
			return
		}
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		a.logger.Info("http_request",
			"method", r.Method,
			"path", r.URL.Path,
			"status", rec.status,
			"duration_ms", float64(time.Since(start).Microseconds())/1000.0,
			"remote", clientIP(r),
		)
	})
}

func clientIP(r *http.Request) string {
	if xff := r.Header.Get("X-Forwarded-For"); xff != "" {
		if first, _, ok := strings.Cut(xff, ","); ok {
			return strings.TrimSpace(first)
		}
		return strings.TrimSpace(xff)
	}
	if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		return host
	}
	return r.RemoteAddr
}

func (a *application) handleHealth(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte("ok\n"))
}

func (a *application) handleReady(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	if !a.ready.Load() {
		w.WriteHeader(http.StatusServiceUnavailable)
		_, _ = w.Write([]byte("shutting down\n"))
		return
	}
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte("ready\n"))
}

func (a *application) handleIndex(w http.ResponseWriter, _ *http.Request) {
	data, err := webFS.ReadFile("web/index.html")
	if err != nil {
		http.Error(w, "landing page unavailable", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

type faultView struct {
	Mode             string `json:"mode"`
	LatencyMS        int    `json:"latency_ms,omitempty"`
	ExpiresAt        string `json:"expires_at,omitempty"`
	SecondsRemaining int    `json:"seconds_remaining,omitempty"`
}

func viewForFault(snap faultSnapshot) faultView {
	view := faultView{Mode: faultNone}
	if snap.Active() {
		view.Mode = snap.Mode
		view.LatencyMS = snap.LatencyMS
		view.ExpiresAt = snap.Until.UTC().Format(time.RFC3339)
		remaining := int(time.Until(snap.Until).Seconds())
		if remaining < 0 {
			remaining = 0
		}
		view.SecondsRemaining = remaining
	}
	return view
}

func (a *application) handleStatus(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"service":        "auroraops-api",
		"version":        version,
		"commit":         commit,
		"go_version":     runtime.Version(),
		"hostname":       a.hostname,
		"environment":    a.cfg.Environment,
		"started_at":     a.startedAt.Format(time.RFC3339),
		"uptime_seconds": int(time.Since(a.startedAt).Seconds()),
		"fault":          viewForFault(a.fault.snapshot()),
		"endpoints": map[string]string{
			"health":  "/healthz",
			"ready":   "/readyz",
			"metrics": "/metrics",
			"tasks":   "/api/v1/tasks",
		},
	})
}

func (a *application) handleListTasks(w http.ResponseWriter, _ *http.Request) {
	items := a.tasks.list()
	writeJSON(w, http.StatusOK, map[string]any{
		"items": items,
		"count": len(items),
	})
}

func (a *application) handleGetTask(w http.ResponseWriter, r *http.Request) {
	t, ok := a.tasks.get(r.PathValue("id"))
	if !ok {
		writeError(w, http.StatusNotFound, "task not found")
		return
	}
	writeJSON(w, http.StatusOK, t)
}

func (a *application) handleCreateTask(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Title string `json:"title"`
	}
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON body: "+err.Error())
		return
	}
	req.Title = strings.TrimSpace(req.Title)
	if req.Title == "" {
		writeError(w, http.StatusBadRequest, "title is required")
		return
	}
	if utf8.RuneCountInString(req.Title) > 120 {
		writeError(w, http.StatusBadRequest, "title must be at most 120 characters")
		return
	}
	t := a.tasks.create(req.Title)
	a.metrics.tasks.Set(float64(a.tasks.count()))
	w.Header().Set("Location", "/api/v1/tasks/"+t.ID)
	writeJSON(w, http.StatusCreated, t)
}

func (a *application) handlePatchTask(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Title *string `json:"title"`
		Done  *bool   `json:"done"`
	}
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON body: "+err.Error())
		return
	}
	if req.Title == nil && req.Done == nil {
		writeError(w, http.StatusBadRequest, "provide at least one of title or done")
		return
	}
	if req.Title != nil {
		trimmed := strings.TrimSpace(*req.Title)
		if trimmed == "" {
			writeError(w, http.StatusBadRequest, "title cannot be empty")
			return
		}
		if utf8.RuneCountInString(trimmed) > 120 {
			writeError(w, http.StatusBadRequest, "title must be at most 120 characters")
			return
		}
		*req.Title = trimmed
	}
	t, ok := a.tasks.update(r.PathValue("id"), req.Title, req.Done)
	if !ok {
		writeError(w, http.StatusNotFound, "task not found")
		return
	}
	writeJSON(w, http.StatusOK, t)
}

func (a *application) handleDeleteTask(w http.ResponseWriter, r *http.Request) {
	if !a.tasks.delete(r.PathValue("id")) {
		writeError(w, http.StatusNotFound, "task not found")
		return
	}
	a.metrics.tasks.Set(float64(a.tasks.count()))
	w.WriteHeader(http.StatusNoContent)
}

type demoFaultRequest struct {
	Mode            string `json:"mode"`
	DurationSeconds int    `json:"duration_seconds"`
	LatencyMS       int    `json:"latency_ms"`
}

func (a *application) handleDemoFault(w http.ResponseWriter, r *http.Request) {
	var req demoFaultRequest
	if err := decodeJSON(w, r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON body: "+err.Error())
		return
	}
	req.Mode = strings.ToLower(strings.TrimSpace(req.Mode))
	if req.Mode == "" {
		req.Mode = faultNone
	}
	switch req.Mode {
	case faultNone, faultLatency, faultError:
	default:
		writeError(w, http.StatusBadRequest, "mode must be one of: none, latency, error")
		return
	}

	duration := time.Duration(req.DurationSeconds) * time.Second
	if req.DurationSeconds == 0 {
		duration = defaultFaultDuration
	}
	latencyMS := req.LatencyMS
	if latencyMS == 0 {
		latencyMS = defaultLatencyMS
	}
	snap := a.fault.set(req.Mode, duration, latencyMS)
	status := http.StatusOK
	writeJSON(w, status, map[string]any{
		"fault":   viewForFault(snap),
		"message": "demo fault updated",
	})
}

func (a *application) handleDemoFaultStatus(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"fault": viewForFault(a.fault.snapshot()),
	})
}

func decodeJSON(w http.ResponseWriter, r *http.Request, dst any) error {
	r.Body = http.MaxBytesReader(w, r.Body, 1<<20)
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return err
	}
	return nil
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(false)
	_ = enc.Encode(payload)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}

func (a *application) logConfig() {
	a.logger.Info("starting auroraops-api",
		"version", version,
		"commit", commit,
		"environment", a.cfg.Environment,
		"port", a.cfg.Port,
		"go_version", runtime.Version(),
	)
}

func main() {
	cfg := loadConfig()
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo}))
	app := newApplication(cfg, logger)
	app.logConfig()

	srv := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           app.routes(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      20 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	errCh := make(chan error, 1)
	go func() {
		logger.Info("http server listening", "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
		close(errCh)
	}()

	select {
	case err := <-errCh:
		if err != nil {
			logger.Error("http server failed", "error", err)
			os.Exit(1)
		}
		return
	case <-ctx.Done():
		logger.Info("shutdown signal received")
	}

	app.ready.Store(false)
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		logger.Error("graceful shutdown failed", "error", err)
		_ = srv.Close()
	}
	logger.Info("auroraops-api stopped", "uptime_seconds", int(time.Since(app.startedAt).Seconds()))
	_, _ = fmt.Fprintln(os.Stderr, "")
}
