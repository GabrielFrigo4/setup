# 💻 Perfis Opt-In de Hardware (`hosts/`)

> Receitas específicas de hardware físico isoladas do provisionamento portátil principal (`freebsd/` e `linux/`).

---

## 🎯 Finalidade

Para preservar a portabilidade universal das receitas em `freebsd/` e `linux/`, ajustes específicos de placas-mãe, drivers DRM específicos, nomes rígidos de interfaces (`re0`, `rtw880`), roteamento de áudio (`hw.snd.default_unit`, `dev.pcm.2`) e políticas ACPI residem nesta pasta como perfis **opt-in**.

Nenhuma receita de `hosts/` é executada automaticamente pelo perfil `base` ou `desktop`; elas são invocadas explicitamente via `setup.sh --profile=host`.

---

## 📂 Catálogo de Hosts

| Perfil                                           | Plataforma | Hardware / Escopo                                                                               |
| :----------------------------------------------- | :--------- | :---------------------------------------------------------------------------------------------- |
| [`vostro3520-freebsd.sh`](vostro3520-freebsd.sh) | FreeBSD    | Dell Vostro 3520 (Intel Alder Lake DRM `< 15.2` / `>= 15.2`, `re0` + `rtw880`, áudio/ACPI/devd) |

### 🎯 Decisões Arquiteturais Intencionais (Dell Vostro 3520)

- **Backend Wi-Fi `VOSTRO_WIFI_BACKEND=wifibox` por padrão (`10.254.0.0/24`):** Contorna deadlock de kernel do driver nativo `if_rtw88` (`RTL8821CE`) no FreeBSD 15.1-p7 usando passthrough PCI `3/0/0`, mantendo os firmwares e `/etc/wpa_supplicant.conf` preservados para retorno **O(1)** via `VOSTRO_WIFI_BACKEND=native`. A sub-rede interna do Wifibox foi isolada para `10.254.0.0/24` para evitar colisão com redes locais `10.0.0.0/24`, com `udhcpd.conf` usando DNS públicos (`1.1.1.1 9.9.9.9 %%DNS%%`) e lease curto (`600s`).
- **Failover `devd` + `net-auto-switch` + `net-watchdog` em vez de `lagg0`:** Delegado à receita [`../freebsd/desktop/network/net-isolation.sh`](../freebsd/desktop/network/net-isolation.sh), mantendo a cascata `re0 > wlan0 > wifibox0 > ue0` com pin manual (`/var/run/net-switch.pin`), `ifconfig_re0="up"` e `ifconfig_wifibox0="up"` (evitando corrida do `/etc/devd/dhclient.conf`), debounce de `2s` com rollback automático para Wi-Fi caso `re0` não receba IPv4/rota em `10s`, e watchdog (`net_watchdog`) com auto-cura em 2 estágios (`wpa_cli reassociate` e `service wifibox restart`).

---

## 🚀 Execução

Executar o perfil opt-in diretamente a partir do clone soberano:

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/setup.sh" --profile=host
```

Ou executar o script do hardware diretamente:

```sh
sh "${XDG_DATA_HOME:-${HOME}/.local/share}/setup/hosts/vostro3520-freebsd.sh"
```
