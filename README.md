# Two-Site Enterprise Infrastructure on AWS

![CI](https://github.com/ayaan0730/Two-Site-Enterprise-Network-on-AWS/actions/workflows/ci.yml/badge.svg)

Two simulated company offices built on AWS, connected by an encrypted **WireGuard site-to-site VPN**, set up automatically, running a **containerized internal API**, and **monitored from the other office**. Everything is Infrastructure as Code.

| Layer | Tools |
|---|---|
| Cloud & networking | AWS (VPC, subnets, route tables, Security Groups, EC2, Elastic IP) |
| Infrastructure as Code | Terraform (reusable `site` module) |
| Site-to-site VPN | WireGuard |
| Configuration management | Ansible (6 roles) |
| Application | FastAPI in Docker (Docker Compose) |
| Monitoring | Prometheus, Grafana, node_exporter |
| CI / security checks | GitHub Actions, Checkov, TFLint, ansible-lint, pytest |

---

## Architecture

```mermaid
flowchart LR
    subgraph A["Site A - VPC 10.10.0.0/16 (application office)"]
        direction TB
        GWA["gw-a 10.10.1.10<br/>WireGuard + NAT gateway<br/>(public subnet, Elastic IP)"]
        APP["app-a 10.10.2.10<br/>FastAPI in Docker :8000<br/>(private subnet)"]
        APP -- "default route" --> GWA
    end

    subgraph B["Site B - VPC 10.20.0.0/16 (monitoring office)"]
        direction TB
        GWB["gw-b 10.20.1.10<br/>WireGuard + NAT gateway<br/>(public subnet, Elastic IP)"]
        MON["mon-b 10.20.2.10<br/>Prometheus :9090 + Grafana :3000<br/>(private subnet)"]
        MON -- "default route" --> GWB
    end

    GWA <== "WireGuard tunnel<br/>UDP 51820, encrypted" ==> GWB
    MON -. "scrapes metrics through the tunnel" .-> APP
    ADMIN(("Admin")) -- "SSH (only from admin IP)" --> GWA
    ADMIN -- "SSH (only from admin IP)" --> GWB
```

### How traffic flows

1. **Office to office:** `mon-b` → route table sends `10.10.0.0/16` to `gw-b` → `gw-b` encrypts it into the WireGuard tunnel → `gw-a` decrypts it and forwards it to `app-a`. Source IPs are kept, so each site sees the real address of the other side.
2. **Private server to internet:** the private subnets have **no public IPs**. Their default route points to their own gateway, which acts as a **NAT instance** (iptables MASQUERADE). This replaces a paid AWS NAT Gateway.
3. **Admin access:** only the two gateways accept SSH, and only from your IP. Private servers are reached by jumping through the gateway.

### IP plan

| Host | Site | Subnet | IP | Role |
|---|---|---|---|---|
| gw-a | A | public `10.10.1.0/24` | 10.10.1.10 (+ Elastic IP) | VPN + NAT gateway |
| app-a | A | private `10.10.2.0/24` | 10.10.2.10 | FastAPI API in Docker |
| gw-b | B | public `10.20.1.0/24` | 10.20.1.10 (+ Elastic IP) | VPN + NAT gateway |
| mon-b | B | private `10.20.2.0/24` | 10.20.2.10 | Prometheus + Grafana |
| tunnel | - | `10.99.0.0/24` | 10.99.0.1 / 10.99.0.2 | WireGuard interface `wg0` |

---

## Security design

- **Network isolation:** internal servers sit in private subnets with no public IP.
- **Encrypted site-to-site traffic:** WireGuard (Curve25519 key exchange, ChaCha20-Poly1305). The WireGuard port accepts traffic **only from the other gateway's IP**.
- **Private keys never leave the server:** each gateway generates its own key; Ansible only reads the *public* key. The config loads the private key from a separate `0600` file.
- **Least-privilege firewalls:** SSH only from `admin_cidr` (Terraform rejects `0.0.0.0/0`). Egress is limited to HTTP/HTTPS/NTP plus the two office networks. The default Security Group is emptied.
- **Controlled routing:** gateways only forward traffic between the two offices and from their own office to the internet (`FORWARD` policy `DROP`).
- **Hardened servers:** key-only SSH, no root login, `fail2ban`, automatic security updates.
- **Instance hardening:** IMDSv2 required, encrypted EBS volumes.
- **Containers:** non-root user, read-only filesystem, `no-new-privileges`.
- **Secrets:** Grafana password comes from an environment variable and is stored in a root-only `.env` on the server. State files, inventories and keys are git-ignored.
- **CI security checks:** Checkov scans Terraform and the Dockerfile on every push.

---

## Repository structure

```
.
├── terraform/                 # AWS infrastructure
│   ├── main.tf                # two sites + Elastic IPs + generated Ansible inventory
│   ├── modules/site/          # one office: VPC, subnets, routes, firewalls, 2 EC2 servers
│   └── templates/hosts.ini.tftpl
├── ansible/                   # server configuration
│   ├── site.yml               # runs the roles in the right order
│   └── roles/
│       ├── common/            # hostname, packages, SSH hardening, fail2ban, node_exporter
│       ├── nat_gateway/       # IP forwarding, NAT and forwarding firewall
│       ├── wireguard/         # key generation, tunnel config
│       ├── docker/            # Docker Engine + Compose
│       ├── app/               # deploys the FastAPI container
│       └── monitoring/        # Prometheus + Grafana with a ready-made dashboard
├── app/                       # FastAPI service, Dockerfile, unit tests
├── scripts/verify.sh          # end-to-end checks after deployment
└── .github/workflows/ci.yml   # lint, validate, security scan, tests, docker build
```

---

## Deploy it

### Prerequisites

- AWS account and the AWS CLI configured (`aws configure`)
- Terraform >= 1.5, Ansible (ansible-core >= 2.15), an SSH key pair (`ssh-keygen -t ed25519`)

### 1. Create the infrastructure

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars: set admin_cidr to "<your-ip>/32"  (curl -s https://checkip.amazonaws.com)

terraform init
terraform plan
terraform apply
```

Terraform also writes `ansible/inventory/hosts.ini` with the real IP addresses.

### 2. Configure the servers

```bash
cd ../ansible
export GRAFANA_ADMIN_PASSWORD='choose-a-strong-password'
ansible-playbook site.yml
```

### 3. Verify everything works

```bash
cd ..
./scripts/verify.sh
```

It checks the VPN handshake, Site B → Site A API access through the tunnel, internet access through the NAT gateways, and that Prometheus sees every target.

Manual checks:

```bash
# Ping Site A from Site B through the tunnel
ssh -J ubuntu@<gw_b_ip> ubuntu@10.20.2.10 "ping -c 3 10.10.2.10"

# Call the API in Site A from Site B
ssh -J ubuntu@<gw_b_ip> ubuntu@10.20.2.10 "curl -s http://10.10.2.10:8000/employees"

# Tunnel status
ssh ubuntu@<gw_a_ip> "sudo wg show"
```

### 4. Open Grafana

```bash
ssh -L 3000:10.20.2.10:3000 ubuntu@<gw_b_ip>
```

Then open http://localhost:3000 (user `admin`) → dashboard **Two-Site Enterprise Overview**: targets up/down, CPU, memory, disk, WireGuard tunnel traffic, API requests per second and p95 latency.

### 5. Destroy everything (avoid charges)

```bash
cd terraform
terraform destroy
```

---

## Cost

Four `t3.micro` instances, two Elastic IPs, no NAT Gateway, no load balancer. Free-tier credits cover it if you **run `terraform destroy` after each session**. AWS bills public IPv4 addresses by the hour, so don't leave it running.

---

## Design decisions

| Decision | Why |
|---|---|
| WireGuard instead of VPC Peering / AWS Site-to-Site VPN | Real offices are not inside AWS. A VPN between two Linux gateways is how you would connect an on-premise office, and it costs nothing extra. |
| Gateway doubles as NAT instance | Avoids the hourly cost of AWS NAT Gateways while keeping servers private. |
| Non-overlapping CIDRs (10.10/16, 10.20/16) | Routers must be able to tell the two networks apart. Overlapping ranges make site-to-site routing impossible without NAT. |
| No MASQUERADE for site-to-site traffic | Keeps real source IPs, so firewalls and logs show which server is talking. |
| Terraform generates the Ansible inventory | No copying IP addresses by hand, so the two tools stay in sync. |
| Prometheus pull model across the tunnel | Monitoring lives in a different office from the app, which proves the VPN carries real traffic. |

---

## CI pipeline

Each push runs:

1. `terraform fmt -check`, `terraform validate`, **TFLint** (with AWS rules)
2. **Checkov** security scan of Terraform and the Dockerfile
3. **ansible-lint** (production profile)
4. **pytest** unit tests for the API, then a **Docker build**

## Possible extensions

- Run Site B in a second AWS region (provider alias)
- Alertmanager alerts when the tunnel goes down
- Suricata IDS on the gateways to detect attacks on the tunnel endpoints
