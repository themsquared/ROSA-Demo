# Solo Enterprise for Istio (Ambient) + Egress Waypoint for RDS

This directory installs the **Solo distribution of Istio** in **Ambient mode** per the [Single cluster quickstart](https://docs.solo.io/gloo-mesh/latest/quickstart/single/), then configures an **egress waypoint** with **AuthorizationPolicies** so that:

- Only workloads in **`rds-demo-1`** can reach **RDS instance 1**
- Only workloads in **`rds-demo-2`** can reach **RDS instance 2**
- Cross-access (e.g. app in rds-demo-1 talking to RDS2) is denied

## Prerequisites (before you begin)

- EKS cluster and two RDS instances already created (Terraform)
- `kubectl` and **Helm** installed
- **Cluster name** must be alphanumeric, lowercase, start with a letter (Kubernetes DNS label); e.g. `rosa-demo-eks`
- **Solo license key** for the Solo distribution of Istio: `SOLO_ISTIO_LICENSE_KEY` (contact Solo for a license)

## Install order

1. **Install an ambient mesh** – Gateway API CRDs → Gloo Operator → ServiceMeshController (matches [quickstart](https://docs.solo.io/gloo-mesh/latest/quickstart/single/#install-an-ambient-mesh)).
2. **Two egress waypoints** – One per RDS (`egress-waypoint-rds1`, `egress-waypoint-rds2`). TCP AuthorizationPolicy cannot match on destination host, so we use one waypoint per RDS and allow by source namespace only.
3. **ServiceEntries** – RDS1 bound to waypoint-rds1, RDS2 bound to waypoint-rds2.
4. **AuthorizationPolicies** – On each waypoint: allow only `rds-demo-1` on waypoint-rds1, only `rds-demo-2` on waypoint-rds2 (by source namespace + port; no `hosts` for TCP).
5. **App namespaces in mesh** – Label `rds-demo-1` and `rds-demo-2` with `istio.io/dataplane-mode=ambient`.

## 1. Install an ambient mesh

Follow the [Single cluster – Install an ambient mesh](https://docs.solo.io/gloo-mesh/latest/quickstart/single/#install-an-ambient-mesh) steps. Summary:

```bash
export CLUSTER_NAME=rosa-demo-eks   # alphanumeric, lowercase, start with letter
export SOLO_ISTIO_LICENSE_KEY=<your-license-key>

# 1. Gateway API CRDs (required for waypoints)
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.4.0/standard-install.yaml

# 2. Gloo Operator
helm install gloo-operator oci://us-docker.pkg.dev/solo-public/gloo-operator-helm/gloo-operator \
  --version 0.4.4 \
  -n gloo-mesh \
  --create-namespace \
  --set manager.env.SOLO_ISTIO_LICENSE_KEY=${SOLO_ISTIO_LICENSE_KEY}

# 3. Verify operator
kubectl get pods -n gloo-mesh -l app.kubernetes.io/name=gloo-operator

# 4. ServiceMeshController (Ambient, Solo Istio 1.28.1)
kubectl apply -n gloo-mesh -f - <<EOF
apiVersion: operator.gloo.solo.io/v1
kind: ServiceMeshController
metadata:
  name: managed-istio
  labels:
    app.kubernetes.io/name: managed-istio
spec:
  dataplaneMode: Ambient
  installNamespace: istio-system
  version: 1.28.1
EOF

# 5. Verify Istio control and data plane
kubectl get pods -n istio-system
```

You should see `istio-cni-node-*`, `istiod-gloo-*`, and `ztunnel-*` pods. The operator detects your platform (e.g. EKS) and configures settings accordingly.

**Optional – Gloo UI (management plane):** To use the Gloo UI for observability and insights, you can later install the Gloo management plane per [Optional: Analyze your mesh with Gloo UI observability](https://docs.solo.io/gloo-mesh/latest/quickstart/single/#optional-analyze-your-mesh-with-gloo-ui-observability). The ambient mesh above does not require it.

## 2. Create egress waypoints and RDS policies

**Run these from the repository root** (the directory that contains `istio/` and `terraform/`), not from inside `terraform/`.

```bash
# From repo root:
cd /path/to/ROSA\ Demo

# Egress namespace + two waypoints (one per RDS; required for TCP authz)
kubectl apply -f istio/02-egress-waypoint.yaml

# Wait for both waypoint deployments
kubectl -n istio-egress rollout status deployment/egress-waypoint-rds1
kubectl -n istio-egress rollout status deployment/egress-waypoint-rds2

# Substitute RDS endpoints and apply ServiceEntries (04 has no placeholders)
export RDS1_ENDPOINT=$(terraform -chdir=terraform output -raw rds1_endpoint 2>/dev/null || echo "REPLACE_RDS1")
export RDS2_ENDPOINT=$(terraform -chdir=terraform output -raw rds2_endpoint 2>/dev/null || echo "REPLACE_RDS2")
envsubst '${RDS1_ENDPOINT} ${RDS2_ENDPOINT}' < istio/03-serviceentries-rds.yaml | kubectl apply -f -
kubectl apply -f istio/04-egress-authz-rds.yaml

# Optional: enable access logs for both waypoints
kubectl apply -f istio/05-telemetry-waypoint-accesslogs.yaml
```

If you don’t use `envsubst`, edit `03-serviceentries-rds.yaml` and replace `${RDS1_ENDPOINT}` and `${RDS2_ENDPOINT}` with the Terraform outputs before applying.

**View waypoint access logs:**
```bash
kubectl logs -n istio-egress deployment/egress-waypoint-rds1 -c istio-proxy -f
kubectl logs -n istio-egress deployment/egress-waypoint-rds2 -c istio-proxy -f
```

## 3. Add app namespaces to the mesh

The namespaces `rds-demo-1` and `rds-demo-2` must be in the ambient mesh so egress is routed through the waypoint. This is already done in `kubernetes/rds-demo-1.yaml` and `kubernetes/rds-demo-2.yaml` via the label `istio.io/dataplane-mode=ambient`. If you created those namespaces without the label, add it:

```bash
kubectl label namespace rds-demo-1 istio.io/dataplane-mode=ambient --overwrite
kubectl label namespace rds-demo-2 istio.io/dataplane-mode=ambient --overwrite
```

## Verification

### 1. ServiceEntry is bound to the waypoint

Traffic to the ServiceEntry host is only routed through the waypoint if the entry is bound:

```bash
kubectl get serviceentry -n istio-egress -o wide
kubectl get serviceentry rds-1 rds-2 -n istio-egress -o yaml | grep -A5 "status:"
```

Look for `type: istio.io/WaypointBound` and `message: Successfully attached to waypoint` in `status.conditions`. If present, traffic to that host goes through the waypoint.

### 2. Ztunnel logs show traffic to the waypoint

When a pod in the mesh connects to an external host that has a ServiceEntry with a waypoint, the **ztunnel** on the pod’s node logs the connection with the **waypoint** as the destination workload. Get the node of an app pod, then the ztunnel on that node:

```bash
# Node where an app pod is running
kubectl get pod -n rds-demo-1 -l app=rds-connect-app -o wide
# List ztunnels (one per node)
kubectl get pods -n istio-system -l app=ztunnel -o wide
# Logs from the ztunnel on the same node as the app (replace NODE_NAME)
kubectl logs -n istio-system -l app=ztunnel --tail=100 | grep -E "rds-demo-1|egress-waypoint|5432"
```

You should see log lines with `dst.workload="egress-waypoint-..."`, `dst.namespace="istio-egress"`, and `dst.service` equal to your RDS hostname when the app connects to RDS.

### 3. Waypoint pod logs (Envoy)

The egress waypoints are Envoy proxies. Connections show up in their logs:

```bash
kubectl logs -n istio-egress deployment/egress-waypoint-rds1 -c istio-proxy --tail=50
kubectl logs -n istio-egress deployment/egress-waypoint-rds2 -c istio-proxy --tail=50
```

Trigger a connection from an app pod to RDS, then check again; you should see corresponding activity (e.g. downstream/upstream connection logs).

### 4. Policy behavior

- From a pod in `rds-demo-1`, connecting to **RDS1** should succeed; connecting to **RDS2** should be denied (RBAC/connection failure).
- From a pod in `rds-demo-2`, connecting to **RDS2** should succeed; connecting to **RDS1** should be denied.

If both namespaces could reach both RDS instances, traffic might not be going through the waypoint (or the waypoint policy isn’t applied).

---

## Troubleshooting: "server closed the connection unexpectedly"

Traffic reaches the waypoint (destination 240.240.0.x) but RDS closes the connection. Common causes:

### 1. SSL/TLS and the waypoint

RDS expects TLS. The client (psycopg2) talks to the waypoint; the waypoint does TCP passthrough to RDS. Ensure the client uses TLS and that the waypoint isn’t breaking the stream.

**Try in your `DATABASE_URL`:** add `?sslmode=require` so the client clearly uses TLS:

```text
postgresql://admin:PASSWORD@<rds-endpoint>:5432/demodb1?sslmode=require
```

(If you use `sslmode=disable` and RDS forces SSL, RDS will close the connection.)

### 2. See why the waypoint or RDS closed the connection

While reproducing the failure, watch waypoint (Envoy) logs:

```bash
kubectl logs -n istio-egress deployment/egress-waypoint-rds1 -c istio-proxy -f --tail=20
```

Look for `upstream reset`, `connection reset`, or `connection termination` when the app connects. That shows whether the waypoint or the upstream (RDS) closed the connection.

### 3. Confirm a pod in the cluster can reach RDS

The waypoint container (istio-proxy) has no `nc` or `openssl`. Use a temporary debug pod in the same namespace:

```bash
# TCP check (replace <rds1-endpoint> with your RDS hostname)
kubectl run -n istio-egress debug-rds --rm -it --restart=Never --image=busybox:1.36 -- nc -zv <rds1-endpoint> 5432
```

Example:

```bash
kubectl run -n istio-egress debug-rds --rm -it --restart=Never --image=busybox:1.36 -- nc -zv <rds1-endpoint> 5432
```

If that succeeds, RDS is reachable from the cluster. If the app still fails, the issue is likely TLS or the waypoint handling the stream. For a quick TLS check from a pod that has `openssl`:

```bash
kubectl run -n istio-egress debug-rds --rm -it --restart=Never --image=alpine:3.19 -- sh -c "apk add --no-cache openssl 2>/dev/null; openssl s_client -connect <rds1-endpoint>:5432 -brief </dev/null 2>&1 | head -5"
```

### 4. Bypass the waypoint temporarily (to confirm RDS is fine)

To confirm RDS and the app work without the mesh, run the app from a pod that is **not** in the mesh (no `istio.io/dataplane-mode=ambient` label on the namespace/pod). It will connect directly to RDS. If that works, the issue is specific to the waypoint path (TLS passthrough or Envoy TCP handling).

---

## Cleanup

```bash
kubectl delete -f istio/05-telemetry-waypoint-accesslogs.yaml
kubectl delete -f istio/04-egress-authz-rds.yaml  # or delete after envsubst
kubectl delete -f istio/03-serviceentries-rds.yaml
kubectl delete -f istio/02-egress-waypoint.yaml
# Uninstall Istio and Solo per their docs
```
