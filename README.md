# dots

Configuração NixOS multi-host com flakes, Home Manager e módulos por domínio. Cada host seleciona as capacidades de que precisa; a configuração e os testes ficam no próprio repositório.

> O flake descreve o estado **desejado**, não necessariamente o sistema em execução. O `desktop` já roda NixOS. A revisão declarada, a geração ativa e a geração bootada podem diferir.

## Arquitetura

```mermaid
flowchart TD
  F[flake.nix] --> I[import-tree + flake-parts]
  I --> M[modules/]
  M --> H[hosts: desktop / lab / ordis]
  M --> S[system + server]
  M --> C[checks]
  H --> N[NixOS]
  H --> HM[Home Manager, quando selecionado]
```

- `modules/hosts/<host>/modules.nix` seleciona capacidades para cada máquina; `_hardware-configuration.nix` é importado explicitamente.
- `modules/system/` reúne módulos de sistema, terminal, interface gráfica, usuários e rede.
- `modules/server/` contém serviços reutilizáveis, como Pi-hole.
- `modules/nix/` monta os outputs e define checks; `checks/` contém verificações de comportamento.
- `base` reúne a configuração comum de CLI, `gui` a interface gráfica e `desktop-personal` as capacidades exclusivas do desktop. Ordis não recebe Home Manager.

## Hosts

| Output | Papel | Estado |
| --- | --- | --- |
| `desktop` | Estação pessoal com Home Manager, Niri e i3 | NixOS em uso |
| `ordis` | Servidor doméstico com Pi-hole, SSH e Tailscale | NixOS em uso |
| `lab` | VM isolada, sem rede nem compartilhamento do host | Somente testes |

## Verificar

Em Linux x86_64 com Nix e flakes habilitados:

```sh
nix fmt -- --check flake.nix
nix flake check --show-trace --no-write-lock-file
nix build --no-link --no-write-lock-file .#nixosConfigurations.ordis.config.system.build.toplevel
```

Troque `ordis` por `desktop` ou `lab` conforme o alvo. Os testes de runtime em KVM são packages separados, por exemplo `nix build --no-link -L .#packages.x86_64-linux.secret-runtime`. Build e VM não ativam a configuração nem validam o hardware real. A CI executa checks e builds dos hosts, mas não todos os testes de runtime.

Use `nix flake update pi herdr` para atualizar só Pi e Herdr, ou `nix flake update` para atualizar todos os inputs. O Pi segue a branch oficial [`stable`](https://github.com/earendil-works/pi/tree/stable). O Herdr usa [`herdr-nix`](https://github.com/herdrdev/herdr-nix), o flake oficial que empacota binários de releases estáveis com hashes fixos. Ele não segue a branch de desenvolvimento do Herdr. O `flake.lock` fixa as revisões resolvidas; revise e versione o diff ao atualizar.

O workflow roda `nix flake update` semanalmente ou sob demanda para um advisory. Ele propõe só mudanças no `flake.lock` e solicita os checks, sem merge ou deploy. A publicação exige que a política do repositório permita que o GitHub Actions crie PRs. Se a publicação falhar, confira o log e a política antes de autorizar qualquer mudança de permissões; uma tentativa posterior reutiliza a branch do mesmo candidato.

## Segredos

SOPS/age guarda apenas **ciphertext** no Git. O módulo consumidor declara a fonte cifrada e a entrega em runtime; identidades age privadas, passphrases e tokens não entram no Git, no Nix store ou em logs publicados. Novas credenciais cifradas podem pertencer ao módulo que as utiliza, sem criar um arquivo central com todos os segredos.

- **Desktop:** a identidade age de recuperação é externa ao checkout. No sistema instalado, o sops-nix exige `/var/lib/sops-nix/key.txt` (`root:root`, `0600`), em diretório `0700`; no instalador, use o mesmo caminho sob `/mnt`. Guarde uma cópia recuperável independentemente da chave SSH cifrada. A chave SSH pessoal é entregue em `/run/secrets/rinyaresu-ssh-key` e ainda requer sua passphrase.
- **Ordis:** o hash administrativo do Pi-hole e o token DNS da Cloudflare são provisionados fora do Git, respectivamente em `/var/lib/pihole-secrets/admin-hash` e `/var/lib/pihole-secrets/cloudflare-dns-token`. Provisione o hash com `sudo pihole-admin-hash` e o token Cloudflare com permissão limitada à zona (`DNS: Edit`, `Zone: Read`), ambos fora do Git e com modo `0600`. TLS/ACME, Gravity e bancos de dados são estado persistente, não dados que um rebuild Nix restaura.
- **Tailscale:** cada instalação faz login próprio e mantém seu estado local. Não copie identidades ou estado de outro dispositivo.

## Instalação e recuperação

**Desktop NixOS:** obtenha uma revisão Git conhecida e o backup da identidade age por canais independentes da chave SSH que será restaurada. Antes de instalar, confirme o disco Linux e a EFI correta, preserve o disco/EFI do Windows, faça backup e confira o [layout Disko](modules/hosts/desktop/_disko-layout.nix). Na migração CachyOS → NixOS, o `formatMount` protegido exige inventário privado fora do Git, revisão e autorização separadas. O guard só funciona nessa migração: não serve para reinstalar, e o modo genérico de destruição está desabilitado. Use a entrada UEFI independente para iniciar o Windows. O instalador só deve ser usado após montar corretamente o sistema em `/mnt` e provisionar a identidade age no destino, com permissões restritas.

```sh
# Somente após identificar e montar o alvo autorizado em /mnt
nixos-install --option experimental-features 'nix-command flakes' --flake .#desktop
nixos-enter --root /mnt -c 'passwd rinyaresu'
```

No primeiro login, desbloqueie a identidade SSH quando o askpass solicitar. O `pi-config-restore` restaura Home e Agent se estiverem ausentes e instala as dependências de execução de `herdr-codemode` pelo lockfile do Agent. O primeiro restore precisa de acesso aos repositórios e ao registry npm. Ele não atualiza checkouts nem restaura sessões ou contas externas.

O desktop também instala [Oh My Pi](https://omp.sh) como `omp`, sem substituir `pi` ou `ai`. Atualize a versão e o hash do binário oficial no [módulo do OMP](modules/system/interfaces/cli/ai/omp.nix), não com `omp update`.

O Tern da Stencil usa um arquivo do beta que não está no Git. Baixe a versão Linux x86-64 no [portal da Stencil](https://build.stencil.so/tern). Antes do build, importe o arquivo para o Nix store:

```sh
nix store prefetch-file "file://$HOME/Downloads/Tern-0.9.58-linux-x86_64.tar.gz"
```

O [módulo do Tern](modules/system/interfaces/gui/apps/tern.nix) fixa a versão e o SHA-256. Guarde o arquivo fora do Git caso precise importá-lo novamente. O build normal do desktop precisa desse arquivo no store. A CI pública compila uma variante do mesmo desktop com `programs.stencil-tern.enable = false`, sem acesso ao tarball; valide localmente o build completo ao mudar o Tern. Para atualizar, troque a versão e o hash no módulo. Não use o atualizador do aplicativo para a instalação no Nix store.

O serviço de restore inicia automaticamente no login e volta a rodar quando os manifestos da extensão mudam, inclusive após um `git pull` do Agent. Falhas transitórias geram nova tentativa e ficam no journal de `pi-config-restore.service`. Uma atualização válida troca as dependências de forma atômica e mantém o conjunto anterior no diretório de estado do usuário (`pi-extension-deps/`). Na primeira migração, um `node_modules` sem registro é adotado apenas se seu conteúdo corresponder a uma instalação validada pelo lockfile. Se divergir, a árvore inteira é guardada como backup antes de usar as novas dependências; edições nela não são reaplicadas. Uma árvore já gerenciada que for alterada ou ficar incompleta não é substituída automaticamente.

O desktop usa Limine; preserve gerações e mídias de recuperação, e não dependa apenas de `nix-env --rollback` para o próximo boot.

**Monitoramento do Ordis:** `services.homelabMonitoring.enable` é opt-in. O Grafana OSS usa SQLite. O Prometheus coleta a cada 30 segundos e retém até 30 dias. O limite de retenção de blocos é 4 GiB, abaixo do orçamento de 5 GB para reservar espaço ao WAL e ao head. Não é uma quota de disco. Confirme o crescimento e a latência no HDD antes de persistir a implantação; acione o plano de recuperação se faltar espaço ou se o DNS piorar. As sondas testam o DNS do Pi-hole e do DNSCrypt, sem ler o histórico de consultas. Prometheus e os exporters escutam apenas no loopback. O Tunnel dedicado exige o `team` e o `audience` da aplicação Grafana do Access e valida seu JWT antes de encaminhar ao Grafana; proteja todo o hostname também na borda. As credenciais do Grafana, do Tunnel e do Discord são arquivos de runtime entregues por systemd. O tráfego é agregado em bytes RX/TX apenas da interface LAN configurada. O SMART só consulta a unidade inteira indicada em `smartDevice`, sem varredura nem acordar um disco ATA em standby; confirme o dispositivo no host antes de habilitar. Telemetria SMART inclui só disponibilidade da amostra, saúde e temperatura, nunca modelo ou serial. Execute `nix build --no-link -L .#packages.x86_64-linux.monitoring-runtime` para validar o monitoramento em VM.

**Ordis:** antes de aplicar mudanças, confira uma conexão SSH **nova**, sudo, DNS e o estado efetivo do firewall. Guarde uma geração funcional e backups consistentes dos dados do Pi-hole/Gravity e das credenciais externas. Teste a alteração antes de persistir; rollback Nix não reverte bancos migrados. Em caso de falha de rede ou boot, use console físico ou mídia de recuperação. O Pi-hole mantém um listener de recuperação em `127.0.0.1:8080`, acessível por túnel SSH autorizado. Para o legado de CA privada da geração 9, consulte o histórico do [PR #6](https://github.com/Rinyaresu/dots/pull/6) e do [PR #7](https://github.com/Rinyaresu/dots/pull/7), além do material privado preservado.

**Acesso remoto ao desktop:** SSH de entrada só é liberado pelo Tailscale com grant e chave OpenSSH. Chaves públicas autorizadas são provisionadas em `/var/lib/desktop-ssh/authorized_keys/rinyaresu`; privadas permanecem nos clientes. Para um dispositivo novo, faça login interativo na tailnet e valide uma conexão nova, sem reutilizar o estado Tailscale anterior. No cliente atualmente fixado, o fluxo observado é `sudo tailscale debug localapi POST login-interactive >/dev/null`; valide a versão antes de reaplicá-lo, sem executar `up --reset` por tentativa. A política real de acesso pertence ao host e à tailnet, não a este README.

Alterações de disco, deploy, reboot e rotação de credenciais são operações separadas dos checks e precisam de autorização e caminho de recuperação. Investigações, comandos excepcionais e evidências de implantação ficam nos respectivos PRs.
