#!/usr/bin/env bash
# End-to-end checks after `terraform apply` + `ansible-playbook site.yml`.
# Run from the repository root:  ./scripts/verify.sh
set -euo pipefail

KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519}"
TF="terraform -chdir=terraform"

GW_A=$($TF output -raw gateway_a_public_ip)
GW_B=$($TF output -raw gateway_b_public_ip)
APP_A=$($TF output -raw app_a_private_ip)
MON_B=$($TF output -raw mon_b_private_ip)

SSH_OPTS=(-i "$KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10)
via() { # via <gateway-ip> <private-ip> <command>
  ssh "${SSH_OPTS[@]}" -o ProxyCommand="ssh ${SSH_OPTS[*]} -W %h:%p ubuntu@$1" "ubuntu@$2" "$3"
}

pass() { echo "  [PASS] $1"; }
fail() { echo "  [FAIL] $1"; FAILED=1; }
FAILED=0

echo "1. WireGuard tunnel is up on both gateways"
for gw in "$GW_A" "$GW_B"; do
  if ssh "${SSH_OPTS[@]}" "ubuntu@$gw" "sudo wg show wg0 latest-handshakes" | grep -qv '\s0$'; then
    pass "handshake on $gw"
  else
    fail "no handshake on $gw"
  fi
done

echo "2. Site B reaches the Site A API through the tunnel"
if via "$GW_B" "$MON_B" "curl -sf http://$APP_A:8000/health" | grep -q '"ok"'; then
  pass "mon-b -> app-a:8000/health"
else
  fail "mon-b cannot reach app-a:8000"
fi

echo "3. Private servers reach the internet through the NAT gateway"
if via "$GW_A" "$APP_A" "curl -sf -o /dev/null https://checkip.amazonaws.com"; then
  pass "app-a has outbound internet"
else
  fail "app-a has no outbound internet"
fi

echo "4. Prometheus sees all targets"
prom_query() { # prom_query <promql>  -> prints the single numeric result
  via "$GW_B" "$MON_B" "curl -s --get --data-urlencode 'query=$1' http://localhost:9090/api/v1/query" \
    | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(int(float(r[0]["value"][1])) if r else 0)'
}
UP=$(prom_query 'sum(up)')
TOTAL=$(prom_query 'count(up)')
if [[ -n "$UP" && "$UP" == "$TOTAL" ]]; then pass "$UP/$TOTAL targets up"; else fail "${UP:-0}/${TOTAL:-?} targets up"; fi

echo
echo "Grafana: ssh -i $KEY -L 3000:$MON_B:3000 ubuntu@$GW_B   then open http://localhost:3000"
exit $FAILED
