#!/usr/bin/env bash
# Run in Bash or Git Bash. Uses terraform output, no secrets in logs.
set -euo pipefail
export SHELL=/bin/bash
cd "$(dirname "$0")/../infra"
key=${IPR4_KEY:-"$HOME/.ipr4-yc/ipr4_ed25519"}
tf=${TF_BIN:-terraform}
yc=${YC_BIN:-yc}
probe=$("$tf" output -raw probe_public_ip)
mkdir -p ../evidence
tmp=$(mktemp -d)
trap 'rm -f "$tmp/ssh_config" "$tmp/hosts" "$tmp/hosts.old"; rmdir "$tmp"' EXIT
cat > "$tmp/ssh_config" <<EOF
Host probe
    HostName $probe
Host web1
    HostName 10.44.0.11
    ProxyJump probe
Host web2
    HostName 10.44.0.12
    ProxyJump probe
Host *
    User ubuntu
    IdentityFile "$key"
    IdentitiesOnly yes
    BatchMode yes
    ConnectTimeout 8
    StrictHostKeyChecking accept-new
    UserKnownHostsFile "$tmp/hosts"
EOF
remote() { ssh -F "$tmp/ssh_config" "$@"; }
stamp() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }
{
  stamp
  echo "SSH ubuntu@$probe"
  echo '$ hostname && ip -brief address'
  remote probe 'hostname && ip -brief address'
} | tee ../evidence/06-ssh.txt
if [[ $("$tf" output -json backend_ips) == '{}' ]]; then exit 0; fi
alb=$("$tf" output -raw alb_ip)
states() {
  "$yc" alb lb target-states ipr4-edge --target-group-name ipr4-targets --backend-group-name ipr4-http --format yaml
}
requests() {
  local i
  if [[ ${IPR4_HTTP_CLIENT:-local} == probe ]]; then
    remote probe "set -e; for i in {1..12}; do curl -fsS --noproxy '*' --connect-timeout 4 --max-time 8 http://$alb/; done"
    return
  fi
  for i in {1..12}; do
    curl -fsS --noproxy '*' --connect-timeout 4 --max-time 8 "http://$alb/"
  done
}
{
  stamp
  echo "Client: ${IPR4_HTTP_CLIENT:-local}, GET http://$alb/"
  states
  before=$(requests)
  echo "$before"
  grep -q 'ipr4-web-1' <<< "$before"
  grep -q 'ipr4-web-2' <<< "$before"
  echo 'Direct access from ipr4-probe while both services are up'
  for host in web1 web2; do
    remote "$host" 'hostname; systemctl is-active ipr4; curl -fsS http://127.0.0.1:8080/health'
  done
  remote probe 'for ip in 10.44.0.11 10.44.0.12; do
    echo "GET http://$ip:8080/"
    rc=0
    curl --noproxy "*" -sS --connect-timeout 4 --max-time 5 http://$ip:8080/ || rc=$?
    echo "curl exit code: $rc"
    [ "$rc" = 28 ] || exit 1
  done'
  restore() { remote web1 'sudo systemctl start ipr4 && systemctl is-active ipr4'; }
  trap restore EXIT
  stamp
  echo 'ipr4-web-1: sudo systemctl stop ipr4'
  remote web1 'sudo systemctl stop ipr4; systemctl is-active ipr4 || true'
  sleep 25
  stamp
  states
  after=$(requests)
  echo "$after"
  [[ $(grep -c 'Hello from ipr4-web-2' <<< "$after") == 12 ]]
  echo 'ipr4-web-1: sudo systemctl start ipr4'
  restore
  trap - EXIT
  sleep 20
  stamp
  states
  recovered=$(requests)
  echo "$recovered"
  grep -q ipr4-web-1 <<< "$recovered"
  grep -q ipr4-web-2 <<< "$recovered"
} 2>&1 | tee ../evidence/08-checks.txt
