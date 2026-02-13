# EKS + 2 RDS Demo (us-west-2)

This demo provisions **one AWS EKS cluster** and **two PostgreSQL RDS instances** in **us-west-2**, then runs a **containerized Python app** in **two namespaces**, each connecting to a different RDS instance via a dynamic `DATABASE_URL`.

## What we're solving for:
Often a customer will want to allow/restrict egress access from certain namespaces, principals, etc to outside resources (ala RDS in this case). Using L4 AuthorizationPolicies with a waypoint and proper ServiceEntries, we can effectively restrict access to only apps running in namespaces.
![Ambient Istio Auth Policy](./assets/diagram.jpg "Waypoint AuthorizationPolicy Flow")

## What's included

- **Terraform**: VPC, one EKS cluster (1.29), and two RDS PostgreSQL 15 instances in private subnets (us-west-2). RDS is reachable only from EKS nodes.
- **Python app**: `app/rds_connect.py` — connects using `DATABASE_URL` (or `DB_*` env vars), prints version/time, inserts a demo row. Supports `LOOP_INTERVAL_SEC` for long-running pods.
- **Dockerfile**: `app/Dockerfile` — containerized app for Kubernetes.
- **Kubernetes**: Two namespaces (`rds-demo-1`, `rds-demo-2`), each with a Secret (dynamic RDS URL) and a Deployment running the same image against a different RDS instance.

## AWS credentials

**Do not put AWS credentials in this repo.** Configure them on the machine where you run Terraform and the AWS CLI. Terraform’s AWS provider and the AWS CLI both use the standard credential chain.

**Option A – AWS CLI (recommended for local use)**

```bash
aws configure
```

Enter your Access Key ID, Secret Access Key, and default region (e.g. `us-west-2`). This writes to `~/.aws/credentials` and `~/.aws/config`. Terraform and `aws eks update-kubeconfig` will use these.

**Option B – Environment variables**

```bash
export AWS_ACCESS_KEY_ID=AKIA...
export AWS_SECRET_ACCESS_KEY=...
export AWS_REGION=us-west-2
# If using temporary credentials (e.g. SSO):
# export AWS_SESSION_TOKEN=...
```

Use these in your shell or in your CI/CD environment. Terraform and the AWS CLI will pick them up.

**Option C – Named profile**

```bash
aws configure --profile myprofile
```

Then use that profile when running Terraform or AWS CLI:

```bash
export AWS_PROFILE=myprofile
terraform plan
```

The **containerized Python app** does not use AWS credentials; it connects to RDS using the username and password in `DATABASE_URL`. If you later switch to IAM database authentication, you would configure credentials (or an IRSA role) for the pods separately.

**Sharing this repo:** Do not commit `terraform/terraform.tfvars` or any `*.tfstate` files (they are in `.gitignore`). The checked-in manifests use placeholders (`REPLACE_*`, `CHANGE_ME`); replace them with your own values when deploying.

---

## Prerequisites

- AWS credentials configured as above (with permissions for EKS, RDS, VPC, etc.)
- Terraform >= 1.0
- Docker (to build the app image)
- `kubectl`
- ECR or another container registry (or use a local image with `imagePullPolicy: IfNotPresent` on the kind/minikube node)

## 1. Create EKS and 2 RDS instances (us-west-2)

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars: set db_password (required)
terraform init
terraform plan
terraform apply
```

Configure kubectl:

```bash
aws eks update-kubeconfig --region us-west-2 --name rosa-demo-eks
```

Get RDS endpoints and DB names for the next step:

```bash
terraform output -json rds_connection_info
# Or individually:
terraform output rds1_endpoint
terraform output rds2_endpoint
terraform output rds1_database_name
terraform output rds2_database_name
```

## 2. Build and push the container image

EKS nodes are **linux/amd64**. If you build on a Mac (e.g. Apple Silicon) you must build for that platform or you’ll get **“no match for platform in manifest”** when the pod pulls the image.

From repo root:

```bash
# Build for EKS (linux/amd64). Required when building on Mac ARM or other non-amd64 hosts.
docker build --platform linux/amd64 -t rds-connect-app:latest ./app
```

- **For EKS**: push to a registry your cluster can pull from (e.g. ECR), then set that image in the manifests:

  ```bash
  aws ecr get-login-password --region us-west-2 | docker login --username AWS --password-stdin <account>.dkr.ecr.us-west-2.amazonaws.com
  docker tag rds-connect-app:latest <account>.dkr.ecr.us-west-2.amazonaws.com/moore/rds-connect-app:latest
  docker push <account>.dkr.ecr.us-west-2.amazonaws.com/moore/rds-connect-app:latest
  ```

  Or build and push in one step for amd64 (replace `<account>` with your AWS account ID):

  ```bash
  docker build --platform linux/amd64 -t <account>.dkr.ecr.us-west-2.amazonaws.com/rds-connect-app:latest ./app
  aws ecr get-login-password --region us-west-2 | docker login --username AWS --password-stdin <account>.dkr.ecr.us-west-2.amazonaws.com
  docker push <account>.dkr.ecr.us-west-2.amazonaws.com/rds-connect-app:latest
  ```

  Then in `kubernetes/rds-demo-1.yaml` and `kubernetes/rds-demo-2.yaml`, set `image` to your ECR URL (replace `REPLACE_ECR_OR_REGISTRY`).

- **For local Kubernetes (kind/minikube)**: load the image into the cluster and keep `image: rds-connect-app:latest` and `imagePullPolicy: IfNotPresent`.

## 3. Set dynamic RDS URLs and deploy to 2 namespaces

Each namespace has its own Secret with `DATABASE_URL` pointing at one RDS instance.

Format: `postgresql://USER:PASSWORD@RDS_ENDPOINT:5432/DATABASE_NAME`

1. Edit **`kubernetes/rds-demo-1.yaml`**: in the Secret `stringData.DATABASE_URL`, replace:
   - `REPLACE_USER` → your RDS username (e.g. from tfvars `db_username`)
   - `REPLACE_PASSWORD` → your `db_password` from tfvars
   - `REPLACE_RDS1_ENDPOINT` → `terraform output -raw rds1_endpoint`
   - Set `image` to your container image (replace `REPLACE_ECR_OR_REGISTRY`)

2. Edit **`kubernetes/rds-demo-2.yaml`**: same for RDS 2 (`REPLACE_RDS2_ENDPOINT`, same user/password and image).

3. Apply both namespaces (each file creates the namespace, Secret, and Deployment):

```bash
kubectl apply -f kubernetes/rds-demo-1.yaml
kubectl apply -f kubernetes/rds-demo-2.yaml
```

4. Check pods and logs (each namespace runs the same app against a different RDS):

```bash
kubectl get pods -n rds-demo-1 -n rds-demo-2
kubectl logs -n rds-demo-1 deployment/rds-connect-app -f
kubectl logs -n rds-demo-2 deployment/rds-connect-app -f
```

You should see connection success, server version, and inserted rows for each RDS.

## 4. Run the Python script locally (optional)

If RDS is reachable from your machine (e.g. bastion or temporary public access):

```bash
cd app
pip install -r requirements.txt
export DATABASE_URL="postgresql://admin:YOUR_PASSWORD@RDS1_ENDPOINT:5432/demodb1"
python rds_connect.py
```

Or use separate env vars: `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`.

## Cleanup

```bash
kubectl delete -f kubernetes/rds-demo-1.yaml
kubectl delete -f kubernetes/rds-demo-2.yaml
cd terraform
terraform destroy
```
