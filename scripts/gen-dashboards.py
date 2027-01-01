import json
import os

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "gitops", "platform", "dashboards")
os.makedirs(OUT, exist_ok=True)


def ds_prom():
    return {"type": "prometheus", "uid": "prometheus"}


def ds_loki():
    return {"type": "loki", "uid": "loki"}


class PanelIds:
    def __init__(self):
        self.n = 0

    def next(self):
        self.n += 1
        return self.n


def target(expr, ref="A", legend=None, instant=False, fmt=None):
    t = {"datasource": ds_prom(), "expr": expr, "refId": ref}
    if legend:
        t["legendFormat"] = legend
    if instant:
        t["instant"] = True
        t["range"] = False
    else:
        t["range"] = True
        t["instant"] = False
    if fmt:
        t["format"] = fmt
    return t


def stat(ids, title, expr, x, y, w, h, unit="none", decimals=2, steps=None, description="", graph="area", legend=None):
    fc = {
        "defaults": {
            "unit": unit,
            "decimals": decimals,
            "color": {"mode": "thresholds"},
            "thresholds": {"mode": "absolute", "steps": steps or [{"color": "green", "value": None}]},
        },
        "overrides": [],
    }
    if description:
        fc["defaults"]["description"] = description
    return {
        "id": ids.next(),
        "type": "stat",
        "title": title,
        "datasource": ds_prom(),
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "fieldConfig": fc,
        "options": {
            "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
            "orientation": "auto",
            "textMode": "auto",
            "colorMode": "value",
            "graphMode": graph,
            "justifyMode": "auto",
            "percentChangeColorMode": "standard",
        },
        "targets": [target(expr, "A", legend)],
    }


def timeseries(ids, title, targets, x, y, w, h, unit="short", description="", draw="line", interpolate="linear",
               fill=10, steps=None, minv=None, maxv=None, stack=False, decimals=None, threshold_style="line"):
    custom = {
        "drawStyle": draw,
        "lineInterpolation": interpolate,
        "lineWidth": 2,
        "fillOpacity": fill,
        "gradientMode": "opacity",
        "showPoints": "never",
        "spanNulls": True,
        "axisPlacement": "auto",
        "axisSoftMin": 0,
        "thresholdsStyle": {"mode": threshold_style} if steps else {"mode": "off"},
        "stacking": {"mode": "normal" if stack else "none", "group": "A"},
    }
    defaults = {
        "unit": unit,
        "color": {"mode": "palette-classic"},
        "custom": custom,
    }
    if steps:
        defaults["thresholds"] = {"mode": "absolute", "steps": steps}
    if description:
        defaults["description"] = description
    if minv is not None:
        defaults["min"] = minv
    if maxv is not None:
        defaults["max"] = maxv
    if decimals is not None:
        defaults["decimals"] = decimals
    return {
        "id": ids.next(),
        "type": "timeseries",
        "title": title,
        "datasource": ds_prom(),
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "fieldConfig": {"defaults": defaults, "overrides": []},
        "options": {
            "legend": {"displayMode": "list", "placement": "bottom", "calcs": []},
            "tooltip": {"mode": "multi", "sort": "desc"},
        },
        "targets": targets,
    }


def table(ids, title, expr, x, y, w, h, description=""):
    fc = {"defaults": {"custom": {"align": "auto", "filterable": True}}, "overrides": []}
    if description:
        fc["defaults"]["description"] = description
    return {
        "id": ids.next(),
        "type": "table",
        "title": title,
        "datasource": ds_prom(),
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "fieldConfig": fc,
        "options": {"showHeader": True, "cellHeight": "sm", "footer": {"show": False}},
        "targets": [target(expr, "A", instant=True, fmt="table")],
    }


def state_timeline(ids, title, expr, x, y, w, h, description=""):
    return {
        "id": ids.next(),
        "type": "state-timeline",
        "title": title,
        "datasource": ds_prom(),
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "description": description,
        "fieldConfig": {
            "defaults": {
                "unit": "none",
                "mappings": [
                    {"type": "value", "options": {"0": {"text": "inativo", "color": "green"}, "1": {"text": "ativo", "color": "red"}}}
                ],
                "thresholds": {"mode": "absolute", "steps": [{"color": "green", "value": None}, {"color": "red", "value": 1}]},
                "color": {"mode": "thresholds"},
            },
            "overrides": [],
        },
        "options": {
            "mergeValues": True,
            "showValue": "auto",
            "alignValue": "left",
            "rowHeight": 0.85,
            "legend": {"displayMode": "list", "placement": "bottom", "calcs": []},
            "tooltip": {"mode": "single", "sort": "none"},
        },
        "targets": [target(expr, "A", "{{mode}}")],
    }


def logs(ids, title, expr, x, y, w, h):
    return {
        "id": ids.next(),
        "type": "logs",
        "title": title,
        "datasource": ds_loki(),
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "options": {
            "showTime": True,
            "showLabels": False,
            "showCommonLabels": False,
            "wrapLogMessage": True,
            "prettifyLogMessage": False,
            "enableLogDetails": True,
            "dedupStrategy": "none",
            "sortOrder": "Descending",
        },
        "targets": [{"datasource": ds_loki(), "expr": expr, "refId": "A", "queryType": "range"}],
    }


def dashboard(uid, title, description, panels, time_from, refresh, tags):
    return {
        "annotations": {"list": []},
        "editable": False,
        "fiscalYearStartMonth": 0,
        "graphTooltip": 1,
        "id": None,
        "links": [
            {"asDropdown": False, "icon": "external link", "includeVars": False, "keepTime": False, "tags": [], "targetBlank": True, "title": "Landing page", "tooltip": "Abrir AuroraOps", "type": "link", "url": "https://app.20-43-8-52.sslip.io"},
            {"asDropdown": False, "icon": "external link", "includeVars": False, "keepTime": False, "tags": [], "targetBlank": True, "title": "GitHub", "tooltip": "Código do projeto", "type": "link", "url": "https://github.com/molktru13/auroraops"},
        ],
        "panels": panels,
        "refresh": refresh,
        "schemaVersion": 39,
        "tags": tags,
        "templating": {"list": []},
        "time": {"from": time_from, "to": "now"},
        "timepicker": {},
        "timezone": "browser",
        "title": title,
        "description": description,
        "uid": uid,
        "version": 1,
        "weekStart": "",
    }


# ---------------------------------------------------------------------------
# Dashboard 1: API SRE
# ---------------------------------------------------------------------------
ids = PanelIds()
api_panels = [
    stat(
        ids,
        "Disponibilidade · 5 min",
        '1 - (sum(rate(aurora_http_requests_total{route=~"tasks|task_item",status=~"5.."}[5m])) / clamp_min(sum(rate(aurora_http_requests_total{route=~"tasks|task_item"}[5m])), 0.001))',
        0, 0, 6, 5, unit="percentunit", decimals=2,
        steps=[{"color": "red", "value": None}, {"color": "orange", "value": 0.995}, {"color": "green", "value": 0.999}],
        description="Disponibilidade das rotas de tarefas (SLI de disponibilidade). SLO: 99,5%.",
    ),
    stat(
        ids,
        "Requisições / s",
        "sum(rate(aurora_http_requests_total[1m]))",
        6, 0, 6, 5, unit="reqps", decimals=2,
        description="Tráfego HTTP total (landing page, status, tarefas e laboratório de falhas).",
    ),
    stat(
        ids,
        "Erros 5xx / s",
        'sum(rate(aurora_http_requests_total{status=~"5.."}[1m]))',
        12, 0, 6, 5, unit="reqps", decimals=2,
        steps=[{"color": "green", "value": None}, {"color": "orange", "value": 0.05}, {"color": "red", "value": 0.3}],
        description="Taxa de respostas 5xx. O alerta AuroraApiHighErrorRate dispara acima de 20% das rotas de tarefas por 30s.",
    ),
    stat(
        ids,
        "Latência p95 · 2 min",
        'histogram_quantile(0.95, sum(rate(aurora_http_request_duration_seconds_bucket{route=~"tasks|task_item"}[2m])) by (le))',
        18, 0, 6, 5, unit="s", decimals=3,
        steps=[{"color": "green", "value": None}, {"color": "orange", "value": 0.25}, {"color": "red", "value": 0.5}],
        description="Percentil 95 da latência das rotas de tarefas. Alerta AuroraApiHighLatency acima de 500 ms.",
    ),
    timeseries(
        ids, "Requisições por rota e status",
        [
            target('sum by (route, status) (rate(aurora_http_requests_total{route=~"tasks|task_item"}[1m]))', "A", "{{route}} · {{status}}"),
        ],
        0, 5, 16, 8, unit="reqps",
        description="Método RED: taxa de requisições das rotas cobertas pelo SLO (tasks e task_item).",
    ),
    table(
        ids, "Alertas disparando agora",
        'ALERTS{alertstate="firing"}',
        16, 5, 8, 8,
        description="Alertas em estado firing no Prometheus. Use o laboratório da landing page para disparar AuroraApiHighErrorRate ou AuroraApiHighLatency.",
    ),
    timeseries(
        ids, "Taxa de erros 5xx · rotas do SLO",
        [
            target('100 * sum(rate(aurora_http_requests_total{route=~"tasks|task_item",status=~"5.."}[5m])) / clamp_min(sum(rate(aurora_http_requests_total{route=~"tasks|task_item"}[5m])), 0.001)', "A", "erro 5xx %"),
        ],
        0, 13, 12, 8, unit="percent", minv=0, maxv=100,
        steps=[{"color": "green", "value": None}, {"color": "orange", "value": 0.5}, {"color": "red", "value": 5}],
        description="Linha tracejada em 0,5% = 100% do orçamento de erro do SLO de 99,5%. Acima de 20% por 30s o alerta crítico dispara.",
    ),
    timeseries(
        ids, "Latência HTTP · p50, p95 e p99",
        [
            target('histogram_quantile(0.50, sum(rate(aurora_http_request_duration_seconds_bucket{route=~"tasks|task_item"}[2m])) by (le))', "A", "p50"),
            target('histogram_quantile(0.95, sum(rate(aurora_http_request_duration_seconds_bucket{route=~"tasks|task_item"}[2m])) by (le))', "B", "p95"),
            target('histogram_quantile(0.99, sum(rate(aurora_http_request_duration_seconds_bucket{route=~"tasks|task_item"}[2m])) by (le))', "C", "p99"),
        ],
        12, 13, 12, 8, unit="s", minv=0,
        steps=[{"color": "green", "value": None}, {"color": "orange", "value": 0.25}, {"color": "red", "value": 0.5}],
        description="Histograma de latência do handler; o fault de latência adiciona 800 ms às rotas de tarefas.",
    ),
    state_timeline(
        ids, "Falha simulada ativa (por modo)",
        "max by (mode) (aurora_demo_fault_active)",
        0, 21, 8, 8,
        description="Estado do laboratório de falhas (TTL padrão de 90s, máximo de 5 min).",
    ),
    stat(
        ids,
        "Orçamento de erro restante · 6 h",
        'clamp_max(1 - (sum(increase(aurora_http_requests_total{route=~"tasks|task_item",status=~"5.."}[6h])) / clamp_min(sum(increase(aurora_http_requests_total{route=~"tasks|task_item"}[6h])), 0.001)) / 0.005, 1)',
        8, 21, 8, 8, unit="percentunit", decimals=1,
        steps=[{"color": "red", "value": None}, {"color": "orange", "value": 0.2}, {"color": "green", "value": 0.5}],
        graph="area",
        description="Quanto do orçamento de erro de 0,5% (SLO 99,5%) ainda resta na janela móvel de 6h. 100% = nenhum erro 5xx no período.",
    ),
    table(
        ids, "Build em produção",
        "aurora_build_info",
        16, 21, 8, 8,
        description="Versão, commit e toolchain Go da instância que está respondendo.",
    ),
    logs(
        ids, "Logs estruturados da API (Loki)",
        '{namespace="aurora", app="aurora-api"}',
        0, 29, 24, 9,
    ),
]
api_dash = dashboard(
    "aurora-api-sre",
    "AuroraOps · API SRE",
    "Golden signals, SLO 99,5%, orçamento de erro, alertas e logs da API Go.",
    api_panels,
    "now-1h",
    "10s",
    ["auroraops", "sre", "slo", "api"],
)

# ---------------------------------------------------------------------------
# Dashboard 2: Platform & FinOps
# ---------------------------------------------------------------------------
ids2 = PanelIds()
platform_panels = [
    stat(
        ids2, "CPU do nó",
        '100 * (1 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])))',
        0, 0, 6, 5, unit="percent", decimals=1,
        steps=[{"color": "green", "value": None}, {"color": "orange", "value": 60}, {"color": "red", "value": 85}],
        description="Uso de CPU do nó k3s (2 vCPU no Standard_B2als_v2).",
    ),
    stat(
        ids2, "Memória disponível",
        "100 * node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes",
        6, 0, 6, 5, unit="percent", decimals=1,
        steps=[{"color": "red", "value": None}, {"color": "orange", "value": 10}, {"color": "green", "value": 20}],
        description="Memória disponível no nó. O alerta AuroraNodeMemoryHigh dispara com menos de 6% disponível por 5 min.",
    ),
    stat(
        ids2, "Disco livre (/)",
        '100 * node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs|overlay"} / node_filesystem_size_bytes{mountpoint="/",fstype!~"tmpfs|overlay"}',
        12, 0, 6, 5, unit="percent", decimals=1,
        steps=[{"color": "red", "value": None}, {"color": "orange", "value": 15}, {"color": "green", "value": 30}],
        description="Espaço livre no disco do sistema (30 GiB, inclui volumes locais do Prometheus, Loki e Grafana).",
    ),
    stat(
        ids2, "Pods em execução",
        'sum(kube_pod_status_phase{phase="Running"})',
        18, 0, 6, 5, unit="none", decimals=0,
        description="Total de pods Running no cluster, de todos os namespaces.",
    ),
    timeseries(
        ids2, "CPU do nó por modo",
        [
            target('100 * sum by (mode) (rate(node_cpu_seconds_total[2m])) / scalar(count(node_cpu_seconds_total{mode="idle"}))', "A", "{{mode}}"),
        ],
        0, 5, 12, 8, unit="percent", minv=0, maxv=100, fill=35, stack=True,
        description="Distribuição do tempo de CPU entre user, system, iowait, steal etc.",
    ),
    timeseries(
        ids2, "Memória RAM e swap",
        [
            target("100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)", "A", "RAM usada %"),
            target("100 * (1 - node_memory_SwapFree_bytes / clamp_min(node_memory_SwapTotal_bytes, 1))", "B", "Swap usada %"),
        ],
        12, 5, 12, 8, unit="percent", minv=0, maxv=100,
        steps=[{"color": "green", "value": None}, {"color": "orange", "value": 75}, {"color": "red", "value": 90}],
        description="Pressão de memória no nó de 4 GiB. Swap de 3 GiB é a válvula de escape, não o estado normal.",
    ),
    timeseries(
        ids2, "Tráfego de rede do nó",
        [
            target('sum(rate(node_network_receive_bytes_total{device!~"lo|veth.*|cni.*|flannel.*"}[2m]))', "A", "recebido"),
            target('sum(rate(node_network_transmit_bytes_total{device!~"lo|veth.*|cni.*|flannel.*"}[2m]))', "B", "enviado"),
        ],
        0, 13, 12, 8, unit="Bps",
    ),
    timeseries(
        ids2, "Disco raiz · livre vs usado",
        [
            target('node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs|overlay"}', "A", "livre"),
            target('node_filesystem_size_bytes{mountpoint="/",fstype!~"tmpfs|overlay"} - node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs|overlay"}', "B", "usado"),
        ],
        12, 13, 12, 8, unit="bytes", fill=20, stack=True,
    ),
    timeseries(
        ids2, "Pods em execução por namespace",
        [
            target("sum by (namespace) (kube_pod_status_phase{phase=\"Running\"})", "A", "{{namespace}}"),
        ],
        0, 21, 12, 8, unit="none", draw="bars", fill=60, decimals=0,
    ),
    timeseries(
        ids2, "Reinícios de containers · últimos 10 min",
        [
            target("sum by (namespace, pod) (increase(kube_pod_container_status_restarts_total[10m])) > 0", "A", "{{namespace}}/{{pod}}"),
        ],
        12, 21, 12, 8, unit="none", decimals=0,
        description="O alerta AuroraPodCrashLooping dispara com mais de 3 reinícios em 10 min por 5 min.",
    ),
    timeseries(
        ids2, "Argo CD · sincronização e saúde das aplicações",
        [
            target("max by (name, sync_status, health_status) (argocd_app_info)", "A", "{{name}} · {{sync_status}} / {{health_status}}"),
        ],
        0, 29, 12, 8, unit="none", interpolate="stepAfter", fill=15, minv=0, maxv=1.5,
        description="Métricas do application-controller do Argo CD. Esperado: Synced / Healthy.",
    ),
    timeseries(
        ids2, "Pegada de memória por componente (FinOps)",
        [
            target('process_resident_memory_bytes{job=~"prometheus|alertmanager|grafana|loki|argocd-.*|aurora-api"}', "A", "{{job}}"),
        ],
        12, 29, 12, 8, unit="bytes", fill=15,
        description="RSS de cada serviço. Ajuda a dimensionar o nó de 4 GiB e justificar o resize a partir do SKU de 1 GiB.",
    ),
    logs(
        ids2, "Logs do namespace aurora (Loki)",
        '{namespace="aurora"}',
        0, 37, 24, 9,
    ),
]
platform_dash = dashboard(
    "aurora-platform",
    "AuroraOps · Plataforma & FinOps",
    "Capacidade do nó k3s, pods, Argo CD, pegada de memória da stack e logs via Loki.",
    platform_panels,
    "now-3h",
    "30s",
    ["auroraops", "kubernetes", "finops", "argocd"],
)

for name, dash in [("aurora-api-sre.json", api_dash), ("aurora-platform.json", platform_dash)]:
    path = os.path.join(OUT, name)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(dash, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"wrote {path} ({os.path.getsize(path)} bytes)")
