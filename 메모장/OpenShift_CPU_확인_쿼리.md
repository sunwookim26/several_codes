# OpenShift 에서 DataStage CPU 확인하는 쿼리

**모니터링(Observe) → 메트릭(Metrics)** 의 쿼리 칸에 한 번에 하나씩 붙여 넣고 **쿼리 실행(Run queries)** 을 누릅니다. 시간 범위는 30분, 새로고침은 30초로 둡니다.

`px-compute` 는 데이터를 처리하는 Pod, `px-runtime` 은 Job 을 관리하는 Pod 입니다.

## 1. CPU 사용량 (코어 수)

```
sum by (pod) (rate(container_cpu_usage_seconds_total{pod=~".*px-(compute|runtime).*", container!=""}[5m]))
```

`1.5` 면 1.5코어를 쓰는 것입니다. 최근 5분 평균이라 짧은 Job 은 실제보다 낮게 보입니다. 값이 잘 나오면 `[5m]` 을 `[2m]` 으로 줄여 더 자세히 봅니다.

## 2. "데이터 포인트를 찾을 수 없음" 이 나올 때

위에서부터 하나씩 실행합니다.

**2-1. 메트릭을 볼 수 있는지**

```
count(container_cpu_usage_seconds_total)
```

**2-2. DataStage Pod 가 보이는지**

```
count by (namespace, pod) (container_cpu_usage_seconds_total{pod=~".*px-.*"})
```

**2-3. 이미 계산된 값으로 보기** (1번 대신 쓸 수 있음)

```
pod:container_cpu_usage:sum{pod=~".*px-.*"}
```

| 결과 | 뜻 | 할 일 |
|---|---|---|
| 2-1 도 안 나옴 | 권한이 없거나 프로젝트 선택이 다름 | 화면 위쪽 프로젝트를 DataStage 가 있는 프로젝트로 바꿈. 그래도 안 되면 플랫폼 담당자에게 메트릭 조회 권한 요청 |
| 2-1 은 나오고 2-2 는 안 나옴 | 볼 수 있는 프로젝트에 DataStage 가 없음 | 위와 같음 |
| 2-2 는 나오고 1번은 안 나옴 | 1번을 잘못 붙여 넣었거나 수집 간격이 긺 | 따옴표가 `"` 인지 확인. 2-3 으로 봄 |

권한이 없으면 **워크로드(Workloads) → Pod → 해당 Pod → 메트릭(Metrics)** 탭의 그래프를 봅니다.

## 3. 최대치(limits) 대비 사용률 (%)

```
100 * sum by (pod) (rate(container_cpu_usage_seconds_total{pod=~".*px-(compute|runtime).*", container!=""}[5m])) / sum by (pod) (kube_pod_container_resource_limits{resource="cpu", pod=~".*px-(compute|runtime).*"})
```

100 에 가까우면 CPU 가 최대치에 막힌 것입니다.

## 4. CPU 설정값 (코어 수)

최대로 쓸 수 있는 양 (limits)

```
sum by (pod) (kube_pod_container_resource_limits{resource="cpu", pod=~".*px-(compute|runtime).*"})
```

보장받는 양 (requests)

```
sum by (pod) (kube_pod_container_resource_requests{resource="cpu", pod=~".*px-(compute|runtime).*"})
```

## 5. CPU 가 막힌 비율 (%)

```
100 * sum by (pod) (rate(container_cpu_cfs_throttled_periods_total{pod=~".*px-(compute|runtime).*", container!=""}[5m])) / sum by (pod) (rate(container_cpu_cfs_periods_total{pod=~".*px-(compute|runtime).*", container!=""}[5m]))
```

0 에 가까우면 막힌 적이 없는 것입니다. 높을수록 최대치에 걸려 기다린 시간이 많습니다.

## 6. 메모리 사용량 (GiB)

```
sum by (pod) (container_memory_working_set_bytes{pod=~".*px-(compute|runtime).*", container!=""}) / 1024 / 1024 / 1024
```

## 결과 보는 법

`px-compute` Pod 하나의 설정이 requests 1, limits 3 일 때입니다.

| 1번 값 | 뜻 |
|---|---|
| 계속 1 아래 | CPU 는 충분함 |
| 1 ~ 2.5 | 보장된 양을 넘어 서버의 여유분을 쓰는 중 |
| 3 가까이에서 평평함 | 최대치에 막힘. 동시에 더 돌려도 빨라지기 어려움 |
