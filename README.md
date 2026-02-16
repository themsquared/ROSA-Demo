# Istio Ambient Egress Workshop: RDS on Red Hat OpenShift on AWS (ROSA)

This workshop shows **Istio ambient egress** on **Red Hat OpenShift on AWS (ROSA)** with **two AWS RDS** (PostgreSQL) instances: a **single egress waypoint**, **ServiceEntries** for each RDS endpoint, and **AuthorizationPolicies that target ServiceEntries** (not the Gateway). Each app namespace can reach only its designated RDS instance.

**Assumptions:** You have a ROSA cluster with Istio in **ambient mode**, and **two RDS instances** already provisioned (e.g. in the same VPC). This README focuses only on **Istio configuration**—no cluster or RDS provisioning steps.

---

## Architecture (skimmable)

- **Two RDS instances:** AWS RDS for PostgreSQL. Egress from the mesh to these endpoints is treated as external traffic.
- **Two app namespaces:** `rds-demo-1` and `rds-demo-2`, **ambient-enabled**, each running an app that connects to one RDS endpoint.
- **One egress waypoint** in `istio-egress`. All egress to RDS is routed through this waypoint.
- **Two ServiceEntries** (one per RDS host), both bound to the **same** waypoint. They register the RDS hostnames and port 5432.
- **Two AuthorizationPolicies**, each **targeting a ServiceEntry** (not the Gateway): only `rds-demo-1` → RDS 1, only `rds-demo-2` → RDS 2.

```mermaid
flowchart LR
  subgraph ns1["namespace: rds-demo-1 (ambient)"]
    A1[app]
  end
  subgraph ns2["namespace: rds-demo-2 (ambient)"]
    A2[app]
  end
  subgraph egress["istio-egress"]
    WP[egress waypoint]
    SE1[ServiceEntry rds-1]
    SE2[ServiceEntry rds-2]
    AP1[Authz → rds-1]
    AP2[Authz → rds-2]
  end
  subgraph aws["AWS RDS"]
    R1[RDS 1]
    R2[RDS 2]
  end
  A1 -->|RDS1 endpoint:5432| WP
  A2 -->|RDS2 endpoint:5432| WP
  WP --> SE1 --> AP1 --> R1
  WP --> SE2 --> AP2 --> R2
```

```
  rds-demo-1 (ambient)       rds-demo-2 (ambient)        istio-egress                    AWS RDS
  ┌─────────────────┐        ┌─────────────────┐         ┌─────────────────────────────┐  ┌─────────────┐
  │ app → RDS 1     │────────│ app → RDS 2     │─────────▶│ 1 waypoint                  │─▶│ RDS 1       │
  └─────────────────┘        └─────────────────┘         │ ServiceEntry rds-1, rds-2   │  │ RDS 2       │
                                                          │ Authz target ServiceEntry   │  └─────────────┘
                                                          └─────────────────────────────┘
```

---

## 1. Prerequisites

- **ROSA** cluster with **Istio ambient** installed (ztunnel, istiod, Gateway API CRDs).
- **Two RDS for PostgreSQL** instances (endpoints and credentials). Use `sslmode=require` in `DATABASE_URL` when routing through the waypoint.
- `kubectl` and a container registry for the demo app image.

---

## 2. Single egress waypoint

Create the egress namespace and **one** waypoint Gateway:

```yaml
# istio/02-egress-waypoint.yaml
apiVersion: v1
kind: Namespace
metadata:
  name: istio-egress
  labels:
    istio.io/dataplane-mode: ambient
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: egress-waypoint
  namespace: istio-egress
spec:
  gatewayClassName: istio-waypoint
  listeners:
    - name: mesh
      port: 15008
      protocol: HBONE
      allowedRoutes:
        namespaces:
          from: All
```

```bash
kubectl apply -f istio/02-egress-waypoint.yaml
kubectl -n istio-egress rollout status deployment/egress-waypoint
```

---

## 3. ServiceEntries for RDS (both bound to the same waypoint)

Register the two RDS endpoints as **MESH_EXTERNAL** and bind both to the **single** egress waypoint. Set the RDS hostnames in `istio/03-serviceentries-rds.yaml` (replace `REPLACE_RDS1_ENDPOINT` and `REPLACE_RDS2_ENDPOINT` with your RDS instance endpoints, e.g. `mydb.xxxx.us-west-2.rds.amazonaws.com`).

```yaml
# istio/03-serviceentries-rds.yaml (excerpt)
apiVersion: networking.istio.io/v1
kind: ServiceEntry
metadata:
  name: rds-1
  namespace: istio-egress
  labels:
    istio.io/use-waypoint: egress-waypoint
spec:
  hosts:
    - mydb1.xxxx.us-west-2.rds.amazonaws.com   # your RDS 1 endpoint
  location: MESH_EXTERNAL
  ports:
    - number: 5432
      name: tcp-postgres
      protocol: TCP
  resolution: DNS
---
# rds-2 same pattern with your RDS 2 endpoint
```

```bash
# Edit istio/03-serviceentries-rds.yaml with your RDS endpoints, then:
kubectl apply -f istio/03-serviceentries-rds.yaml
```

---

## 4. AuthorizationPolicies targeting ServiceEntries (not the Gateway)

Policies are applied **to the ServiceEntry** so only the intended namespace can reach that RDS instance. **Do not** target the Gateway.

```yaml
# istio/04-egress-authz-serviceentry.yaml
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata:
  name: allow-rds-demo-1-to-rds1
  namespace: istio-egress
spec:
  targetRefs:
    - kind: ServiceEntry
      group: networking.istio.io
      name: rds-1
  action: ALLOW
  rules:
    - from:
        - source:
            namespaces: ["rds-demo-1"]
      to:
        - operation:
            ports: ["5432"]
---
apiVersion: security.istio.io/v1
kind: AuthorizationPolicy
metadata:
  name: allow-rds-demo-2-to-rds2
  namespace: istio-egress
spec:
  targetRefs:
    - kind: ServiceEntry
      group: networking.istio.io
      name: rds-2
  action: ALLOW
  rules:
    - from:
        - source:
            namespaces: ["rds-demo-2"]
      to:
        - operation:
            ports: ["5432"]
```

```bash
kubectl apply -f istio/04-egress-authz-serviceentry.yaml
```

**Note:** If your Istio version does not support `targetRefs` to `ServiceEntry`, you may need one waypoint per RDS and policies targeting the waypoint Gateway instead; this workshop uses a single waypoint and ServiceEntry-targeted policies where supported.

---

## 5. App namespaces (ambient) and RDS connection

Deploy the two app namespaces so each connects to one RDS instance. The namespaces **rds-demo-1** and **rds-demo-2** are already **ambient-enabled** in the manifests.

1. **Edit `kubernetes/rds-demo-1.yaml`**: In the Secret `stringData.DATABASE_URL`, set your RDS 1 endpoint, username, password, and database name. Use `?sslmode=require` (the app adds it if omitted). Set `image` to your container registry.
2. **Edit `kubernetes/rds-demo-2.yaml`**: Same for RDS 2.

Example `DATABASE_URL` format:

```text
postgresql://USER:PASSWORD@RDS_ENDPOINT:5432/DATABASE_NAME?sslmode=require
```

Then apply:

```bash
kubectl apply -f kubernetes/rds-demo-1.yaml
kubectl apply -f kubernetes/rds-demo-2.yaml
```

---

## 6. Verify

1. **ServiceEntry status** (bound to waypoint):

   ```bash
   kubectl get serviceentry -n istio-egress -o wide
   kubectl get serviceentry rds-1 rds-2 -n istio-egress -o yaml | grep -A5 "status:"
   ```

   Look for waypoint-bound condition.

2. **Allowed access:**  
   - Pods in `rds-demo-1` connecting to **RDS 1** → should succeed.  
   - Pods in `rds-demo-2` connecting to **RDS 2** → should succeed.

3. **Denied access:**  
   - Pods in `rds-demo-1` connecting to **RDS 2** → should be denied.  
   - Pods in `rds-demo-2` connecting to **RDS 1** → should be denied.

4. **Logs:**

   ```bash
   kubectl logs -n rds-demo-1 deployment/rds-connect-app -f
   kubectl logs -n rds-demo-2 deployment/rds-connect-app -f
   kubectl logs -n istio-egress deployment/egress-waypoint -c istio-proxy -f
   ```

---

## 7. Cleanup

```bash
kubectl delete -f kubernetes/rds-demo-1.yaml
kubectl delete -f kubernetes/rds-demo-2.yaml
kubectl delete -f istio/04-egress-authz-serviceentry.yaml
kubectl delete -f istio/03-serviceentries-rds.yaml
kubectl delete -f istio/02-egress-waypoint.yaml
```

---

## Summary

| Item | What we use |
|------|-------------|
| Platform | **Red Hat OpenShift on AWS (ROSA)** |
| External DB | **Two AWS RDS** (PostgreSQL) instances |
| Egress | **One** egress waypoint (Gateway) in `istio-egress` |
| ServiceEntries | Two (rds-1, rds-2), both bound to the **same** waypoint |
| Auth policies | **Target ServiceEntry** (rds-1, rds-2); do **not** target the Gateway |
| App namespaces | `rds-demo-1`, `rds-demo-2`, **ambient-enabled**, each → one RDS only |

This keeps the README focused on **Istio configuration** for RDS on ROSA so you can skim it and see how one waypoint, ServiceEntries, and ServiceEntry-targeted AuthorizationPolicies fit together.

---

**Other content in this repo:** The `terraform/` directory can be used to provision EKS and RDS if you need reference infrastructure; the workshop assumes RDS and cluster already exist. The `istio/04-egress-authz-rds.yaml` (and the older two-waypoint setup) use Gateway-targeted auth for a different pattern.
