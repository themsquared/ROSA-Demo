# Istio configuration for this repo

The **main workshop** is in the [root README](../README.md): **RDS on Red Hat OpenShift on AWS (ROSA)**. It uses:

- **One egress waypoint** (`istio/02-egress-waypoint.yaml`)
- **ServiceEntries for two RDS endpoints** (`istio/03-serviceentries-rds.yaml`), both bound to that waypoint
- **AuthorizationPolicies that target ServiceEntries** (`istio/04-egress-authz-serviceentry.yaml`), not the Gateway
- App namespaces **rds-demo-1** and **rds-demo-2** (see `kubernetes/rds-demo-1.yaml`, `kubernetes/rds-demo-2.yaml`)

Apply order: waypoint → ServiceEntries (set RDS endpoints) → AuthorizationPolicies → app manifests. No cluster or RDS provisioning in the README.

---

## Optional: Waypoint access logs

```bash
kubectl apply -f istio/05-telemetry-waypoint-accesslogs.yaml
```

Then: `kubectl logs -n istio-egress deployment/egress-waypoint -c istio-proxy -f`

---

## Optional: Two waypoints + Gateway-targeted auth

If your Istio version does not support targeting ServiceEntry in AuthorizationPolicy, you can use **two** egress waypoints (one per RDS) and policies that **target the Gateways**. That pattern uses separate waypoint Gateways and `istio/04-egress-authz-rds.yaml` (Gateway targetRefs). The main workshop uses a single waypoint and ServiceEntry-targeted policies.
