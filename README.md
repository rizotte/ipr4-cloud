# ипр-4. облака

в [отчёте](REPORT.md) я разобрал, как настроил сеть в Yandex Cloud и что произошло с запросами после остановки одного из двух веб-серверов. там же приложил схему и скриншоты из консоли.

[условие задания](https://github.com/Nikfilk2030/missing_semester_hse_cs/tree/main/2026/amcs/year_1/hw_4) · [конфигурация Terraform](infra/) · [журнал запросов](evidence/08-checks.txt)

## как запустить стенд

я использовал Terraform 1.12.2, провайдер Yandex 0.266.0 и Yandex Cloud CLI. команды ниже рассчитаны на Bash с `curl` и OpenSSH. на Windows подойдёт Git Bash.

за работающий стенд списываются деньги. в Billing я настроил уведомления о расходах до запуска. при достижении 50 ₽ уведомление приходит, а ресурсы продолжают работать.

в `yc` я выбрал облако и каталог, а для доступа к ВМ создал отдельный SSH-ключ. в Terraform передал только публичную часть ключа. для доступа по SSH нужен адрес клиента с маской `/32`. в командах ниже ipify определяет этот адрес автоматически. если SSH и HTTPS идут разными маршрутами, в `TF_VAR_admin_cidr` нужен внешний IPv4 именно для SSH.

```bash
yc init
mkdir -p "$HOME/.ipr4-yc"
export IPR4_KEY="$HOME/.ipr4-yc/ipr4_ed25519"
if [ ! -f "$IPR4_KEY" ]; then
  ssh-keygen -t ed25519 -C ipr4-lab -f "$IPR4_KEY"
fi

export YC_TOKEN="$(yc iam create-token)"
export YC_CLOUD_ID="$(yc config get cloud-id)"
export YC_FOLDER_ID="$(yc config get folder-id)"
export TF_VAR_public_key="$(cat "$IPR4_KEY.pub")"
client="$(curl -4fsS --noproxy '*' https://api.ipify.org)"
export TF_VAR_admin_cidr="$client/32"
export TF_VAR_level=8
```

если у ключа есть пароль, перед проверкой его нужно добавить в запущенный SSH-агент командой `ssh-add "$IPR4_KEY"`.

при `TF_VAR_level=8` поднимаются все три ВМ и балансировщик. при `TF_VAR_level=6` из машин остаётся только `ipr4-probe`. зоны размещения заданы в [versions.tf](infra/versions.tf).

```bash
cd infra
terraform init
terraform fmt -check -recursive
terraform validate
terraform test
terraform plan -out=ipr4.tfplan
terraform apply ipr4.tfplan
terraform output
```

в [тестах](infra/tests/topology.tftest.hcl) я проверил оба варианта стенда и убедился, что Terraform отклоняет правило SSH с адресом `0.0.0.0/0`. [все три теста прошли](evidence/terraform-tests.txt). они используют имитацию провайдера. ресурсы в облаке создаёт команда `terraform apply`.

## как я проверял балансировку

после запуска я дождался статуса `HEALTHY` у обоих адресов. дальше все команды выполняются из каталога `infra`.

```bash
yc alb lb target-states ipr4-edge \
  --target-group-name ipr4-targets \
  --backend-group-name ipr4-http --format yaml
```

с моего компьютера запрос к балансировщику завершался по тайм-ауту, поэтому я отправлял HTTP-запросы с `ipr4-probe`. так получилось проверить с одной машины и публичный адрес балансировщика, и прямой доступ к порту 8080 на обоих серверах.

```bash
IPR4_HTTP_CLIENT=probe bash ../scripts/check.sh
```

[скрипт](scripts/check.sh) подключается к веб-серверам через `ProxyJump`. ключ остаётся на клиенте. скрипт отправляет по 12 запросов до остановки `ipr4.service` на первом сервере, после остановки и после повторного запуска. при новом запуске он перезапишет [вывод SSH](evidence/06-ssh.txt) и [журнал проверки](evidence/08-checks.txt).

на уровне 6 балансировщика нет, поэтому команда `yc alb` не нужна. скрипт заканчивает работу после `hostname` и `ip -brief address`.

## удаление ресурсов

после проверки я сохранил план удаления и применил его.

```bash
terraform plan -destroy -out=cleanup.tfplan
terraform apply cleanup.tfplan
terraform state list
yc compute instance list
yc compute disk list
yc alb lb list
yc vpc address list
unset YC_TOKEN
```

без сохранения плана те же ресурсы можно удалить командой `terraform destroy`. в моём случае Terraform [удалил 15 ресурсов](evidence/terraform-destroy.txt). после этого я [проверил каталог](evidence/cleanup.txt) через `yc`.
