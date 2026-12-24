# automotive-workshop-infra-k8s

Infraestrutura Kubernetes e de borda da API da oficina (Fase 3 — Tech Challenge 13SOAT),
em Terraform, no AWS Academy Learner Lab (D1: só a `LabRole`, credenciais de ~4 h).

As decisões de referência estão no repositório da API (`docs/project/fase-3/plano.md` §6.4,
RFC-001..004, ADR-001..004) e o contrato com os outros repositórios em
`specs/cloud-deployment/` de `automotive-workshop-api`.

## Diagrama

```mermaid
flowchart TB
    subgraph cluster["stacks/cluster (1 state)"]
        vpc["VPC 2 AZs<br/>subnets públicas/privadas, NAT"]
        eks["EKS + node group t3.medium 2–4<br/>(LabRole)"]
        ns["namespaces -hml / -prd<br/>Pod Security restricted"]
        ms["metrics-server"]
        nri["nri-bundle (opcional)"]
        sec["Secrets Manager<br/>automotive-workshop/&lt;env&gt;/app"]
    end
    subgraph edge["stacks/edge (1 state por ambiente)"]
        gw["API Gateway HTTP API"]
        link["VPC link"]
        nlb["NLB interno → NodePort"]
    end
    subgraph obs["stacks/observability (1 state por ambiente)"]
        dash["dashboard"]
        alert["alertas"]
        syn["synthetic /ready"]
    end
    gw --> link --> nlb --> eks
    gw -- "login" --> lambda["Lambda (lambda-auth)"]
    eks --- ns
    syn -. "GET /ready" .-> gw
```

## Stacks

| Stack | State (S3) | O que cria |
|---|---|---|
| `stacks/cluster` | `infra-k8s/cluster.tfstate` | VPC (2 AZs, subnets públicas/privadas, 1 NAT), EKS com `LabRole`, node group gerenciado `t3.medium` min 2 / max 4 (D15), add-ons `vpc-cni`/`kube-proxy`/`coredns`, metrics-server (chart 3.14.0), namespaces `automotive-workshop-hml`/`-prd` com Pod Security `restricted` (D7), segredos `automotive-workshop/<env>/app` no Secrets Manager e, opcional, o New Relic `nri-bundle` 9.0.7 |
| `stacks/edge` | `infra-k8s/edge-<env>.tfstate` | Por ambiente (ADR-003): NLB interno → NodePort (30080 hml, 30081 prd) com health check em `/ready`, VPC link, API Gateway HTTP API (`ANY /{proxy+}` e `GET /` → API; `POST /api/v1/auth/customer/login` → Lambda, D5/D19), `X-Correlation-ID` = `$context.requestId`, throttling e access log sem corpo/headers |
| `stacks/observability` | `infra-k8s/observability-<env>.tfstate` | Por ambiente (D8/D18, F3-12): dashboard New Relic (latência por rota, CPU/memória, volume diário de OS, tempo por status, falhas de integração), política de alerta com as condições de `specs/observability/requirements.md` §4 e monitor sintético em `/ready` |

Ordem de dependência entre repositórios:

```
infra-k8s/cluster → infra-db → lambda-auth (por ambiente) → infra-k8s/edge (por ambiente)
                                                          → deploy da API (automotive-workshop-api)
                                                          → infra-k8s/observability (por ambiente)
```

Terraform é dono do cluster, namespaces, metrics-server, New Relic e dos segredos de
aplicação; o deploy da API é dono dos objetos dela (Deployment, Service, HPA, ConfigMap,
Secrets do Kubernetes, Jobs). Nenhum objeto pertence aos dois.

## Primeiro deploy (pela CI, sem ferramentas locais além do `gh`)

Com o Learner Lab iniciado e o PR da Fase 3 da API mergeado na `develop`:

```bash
scripts/set-aws-credentials.sh   # grava as credenciais da sessão nos 4 repositórios × 2 ambientes
scripts/first-deploy.sh          # cluster → banco → Lambda → edge → API → permissões, em ordem
```

- `set-aws-credentials.sh` lê o perfil `[default]` de `~/.aws/credentials` ou o bloco
  "AWS CLI" da página do lab colado na entrada (`scripts/set-aws-credentials.sh < bloco.txt`).
  As credenciais expiram com a sessão (~4 h): rode de novo a cada sessão.
- `first-deploy.sh` dispara as workflows dos quatro repositórios e espera cada uma. Se uma
  etapa falhar, ele mostra o link e o comando para retomar dela
  (`scripts/first-deploy.sh <etapa>`). O bucket de state é criado pelo job `cluster`.
- Se o pacote da imagem no GHCR sair privado, o script para e mostra o link para torná-lo
  público, depois reexecuta o job que falhou.

## Pré-requisitos (externos — dependem do time/AWS)

- Learner Lab iniciado e credenciais em `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`/`AWS_SESSION_TOKEN`.
- Só para uso local (fora da CI): Terraform `1.16.6`, AWS CLI v2, `kubectl`.
- Bucket de state: criado pelo job `cluster` da CI (`scripts/bootstrap-state.sh`, idempotente).
  Sem a variável `TF_STATE_BUCKET`, o nome é `automotive-workshop-tfstate-<id da conta>`.
- **Confirmar no lab**: região (proposta `us-east-1`), versão do EKS (proposta `1.35` —
  `aws eks describe-cluster-versions`), cota de instâncias para 2–4 `t3.medium`.
- Para o New Relic: conta, *license key* (ingest) e *User API key*.

## Uso local

```bash
scripts/bootstrap-state.sh   # uma vez por conta (idempotente)
scripts/tf.sh cluster plan
scripts/tf.sh cluster apply
aws eks update-kubeconfig --name automotive-workshop --region us-east-1 --kubeconfig ./kubeconfig

# depois de infra-db e lambda-auth do ambiente:
scripts/tf.sh edge homologacao apply
scripts/tf.sh edge homologacao output -raw api_endpoint

# New Relic (NEW_RELIC_API_KEY, NEW_RELIC_ACCOUNT_ID, NEW_RELIC_REGION no ambiente):
TF_VAR_newrelic_enabled=true TF_VAR_newrelic_license_key=... scripts/tf.sh cluster apply
scripts/tf.sh observability homologacao apply
```

`edge` sem a Lambda aplicada: `-var=lambda_enabled=false`.

## CI (`.github/workflows/ci.yml`)

- Todo push/PR: `fmt -check`, `init -backend=false` e `validate` dos três stacks; `shellcheck`.
- Apply só com a variável de repositório `CLOUD_DEPLOY_ENABLED=true`:
  - `cluster`: push ou execução manual na `main` (o cluster é único para os dois ambientes);
    cria o bucket de state antes do `apply`;
  - `edge` (+ `observability` se `NEW_RELIC_ENABLED=true`): `develop` → homologação,
    `main` → produção.
- Configuração no GitHub:
  - Environments `homologacao` e `producao` com os secrets `AWS_ACCESS_KEY_ID`,
    `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` (renovar a cada sessão do lab),
    `NEW_RELIC_LICENSE_KEY`, `NEW_RELIC_API_KEY`;
  - variáveis `CLOUD_DEPLOY_ENABLED`, `AWS_REGION`, `NEW_RELIC_ENABLED`, `NEW_RELIC_ACCOUNT_ID`,
    `NEW_RELIC_REGION`, `ALERT_EMAIL`, `LAMBDA_AUTH_ENABLED` e, opcional, `TF_STATE_BUCKET`.

## Segurança

- Os segredos gerados (`random_password`) ficam no state: o bucket é privado, criptografado
  e versionado; `*.tfstate`, `*.tfvars` e `kubeconfig*` estão no `.gitignore`.
- O NLB é interno e só aceita o security group do VPC link; os nós só aceitam o NodePort
  vindo da VPC.
- O access log do API Gateway não registra corpo, headers nem query string (tokens, CPF/CNPJ).

## Validado localmente

`terraform fmt`, `init -backend=false` e `validate` dos três stacks (Terraform 1.16.6),
`shellcheck` 0.11.0 e `actionlint`. **Nada foi aplicado na AWS** — o `plan`/`apply` real
depende das credenciais do Learner Lab.
