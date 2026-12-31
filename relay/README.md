# Relay da Empresa Remota (Cloudflare Free)

Cadastro simples, uma vez só, na conta do dono:
1. Criar conta grátis em dash.cloudflare.com (sem cartão).
2. Workers & Pages → Create → colar `worker.js`, ou via terminal:
   `npx wrangler deploy` nesta pasta (login abre no navegador).
3. Copiar o endereço publicado (ex.: `https://officeagents-relay.SEU-USUARIO.workers.dev`)
   e colar no OfficeAgents em Empresa remota → Endereço do relay.
4. Na empresa física: gerar código de pareamento e compartilhar com quem vai assistir.
   Revogar = gerar código novo (o antigo para de funcionar).

Uso/cota: plano Free, 100 mil requisições/dia; o app só envia quando o estado muda.
Quem gerencia o uso é o dono da conta Cloudflare.
