# AmneziaWG Install

One-shot installation script for an **AmneziaWG VPN server** on Ubuntu/Debian.

The script installs the required AmneziaWG tools, configures the VPN server, creates the first client configuration, enables routing/NAT and configures automatic startup with systemd.

## Features

The installer automatically:

- installs required packages;
- downloads and builds `amneziawg-tools`;
- installs `awg` and `awg-quick`;
- installs the `awg-quick@.service` systemd unit;
- checks whether the current kernel supports AmneziaWG natively;
- builds `amneziawg-go` only when a userspace fallback is required;
- installs a compatible Go toolchain automatically when needed;
- detects the server's external network interface;
- enables IPv4 forwarding;
- configures `iptables` forwarding and NAT;
- generates server and client keys;
- creates the `awg0` server interface;
- creates the first client configuration;
- enables `awg0` at boot;
- starts the VPN immediately.

## Default configuration

| Parameter | Value |
|---|---|
| Interface | `awg0` |
| VPN network | `10.9.0.0/24` |
| Server address | `10.9.0.1/24` |
| Client address | `10.9.0.5/32` |
| UDP port | `51821` |
| Client DNS | `1.1.1.1`, `1.0.0.1` |

Default AmneziaWG parameters:

```ini
Jc = 5
Jmin = 10
Jmax = 50
S1 = 61
S2 = 99
H1 = 982689123
H2 = 2000485206
H3 = 2088980770
H4 = 2146379452
```

You can change these values at the beginning of `install-amneziawg.sh`.

## Requirements

- Ubuntu or Debian
- root access
- Internet connection
- public IPv4 address or UDP port forwarding
- UDP port `51821` allowed by the hosting provider/firewall

Automatic `amneziawg-go` fallback supports:

- `amd64`
- `arm64`

## Installation

Clone the repository:

```bash
git clone https://github.com/daniilsolovey/amneziawg-install.git
cd amneziawg-install
```

Make the installer executable:

```bash
chmod +x install-amneziawg.sh
```

Run:

```bash
sudo ./install-amneziawg.sh
```

If you are already logged in as `root`:

```bash
./install-amneziawg.sh
```

No additional manual configuration is required for the default setup.

## Client configuration

The first client configuration is created here:

```text
/root/awg0-client.conf
```

Display it:

```bash
cat /root/awg0-client.conf
```

Import this configuration into an AmneziaWG-compatible client.

The generated configuration looks like:

```ini
[Interface]
Address = 10.9.0.5/32
PrivateKey = CLIENT_PRIVATE_KEY
DNS = 1.1.1.1, 1.0.0.1

Jc = 5
Jmin = 10
Jmax = 50
S1 = 61
S2 = 99
H1 = 982689123
H2 = 2000485206
H3 = 2088980770
H4 = 2146379452

[Peer]
PublicKey = SERVER_PUBLIC_KEY
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = SERVER_PUBLIC_IP:51821
PersistentKeepalive = 25
```

## Server configuration

The server configuration is stored at:

```text
/etc/amnezia/amneziawg/awg0.conf
```

Permissions are set to:

```text
600
```

The directory:

```text
/etc/amnezia/amneziawg
```

is restricted to root.

## Safe repeated execution

The installer can be run again.

If:

```text
/etc/amnezia/amneziawg/awg0.conf
```

already exists, the script keeps the existing configuration instead of generating a new server key.

This prevents existing clients from being broken by accidental server-key regeneration.

The script will still:

- reinstall/update the AmneziaWG tools;
- verify dependencies;
- enable forwarding;
- restart `awg0`;
- ensure systemd autostart is enabled.

## Check status

Show AmneziaWG state:

```bash
awg show
```

Show the network interface:

```bash
ip addr show awg0
```

Check systemd:

```bash
systemctl status awg-quick@awg0
```

Check autostart:

```bash
systemctl is-enabled awg-quick@awg0
```

Expected output:

```text
enabled
```

Check service state:

```bash
systemctl is-active awg-quick@awg0
```

Expected output:

```text
active
```

## Start / stop / restart

Start:

```bash
systemctl start awg-quick@awg0
```

Stop:

```bash
systemctl stop awg-quick@awg0
```

Restart:

```bash
systemctl restart awg-quick@awg0
```

Enable at boot:

```bash
systemctl enable awg-quick@awg0
```

Enable and start:

```bash
systemctl enable --now awg-quick@awg0
```

## Connected clients

Run:

```bash
awg show
```

A connected peer should eventually show fields such as:

```text
latest handshake: ...
transfer: ... received, ... sent
```

If `latest handshake` is missing, check:

- client public/private keys;
- server public IP;
- UDP port `51821`;
- hosting firewall/security group;
- local server firewall;
- client Internet connection.

## IP forwarding

The installer creates:

```text
/etc/sysctl.d/99-amneziawg.conf
```

with:

```text
net.ipv4.ip_forward=1
```

Check:

```bash
sysctl net.ipv4.ip_forward
```

Expected:

```text
net.ipv4.ip_forward = 1
```

## NAT

The script automatically detects the default external interface.

Example:

```bash
ip route | grep default
```

Output:

```text
default via 78.140.223.1 dev ens192
```

The installer will then configure masquerading through `ens192`.

Equivalent rules:

```bash
iptables -A FORWARD -i awg0 -j ACCEPT
iptables -A FORWARD -o awg0 -j ACCEPT
iptables -t nat -A POSTROUTING -s 10.9.0.0/24 -o ens192 -j MASQUERADE
```

The rules are added when `awg0` starts and removed when it stops.

## Kernel support

The installer tests whether the kernel can create:

```text
type amneziawg
```

If native support exists, no userspace backend is needed.

You may see:

```text
Running amneziawg-go is not required because this kernel has first class support for AmneziaWG.
```

This is normal.

## amneziawg-go fallback

If native AmneziaWG kernel support is unavailable, the installer automatically:

1. installs Go;
2. downloads `amneziawg-go`;
3. builds it;
4. installs `/usr/bin/amneziawg-go`;
5. lets `awg-quick` use it as a userspace fallback.

## Troubleshooting

### `awg-quick@awg0.service could not be found`

Check:

```bash
systemctl cat awg-quick@.service
```

The installer explicitly installs systemd units through `amneziawg-tools`.

### `Unknown device type`

This indicates that the kernel does not provide native AmneziaWG support.

The installer should automatically install `amneziawg-go`.

### Check installed tools

```bash
which awg
which awg-quick
which amneziawg-go
```

`amneziawg-go` may be absent when the kernel has native AmneziaWG support.

### Check listening port

```bash
ss -lunp | grep 51821
```

### Check default interface

```bash
ip route | grep default
```

### Check forwarding

```bash
sysctl net.ipv4.ip_forward
```

### Service logs

```bash
journalctl -u awg-quick@awg0 --no-pager
```

### Restart after editing the config

After changing:

```text
/etc/amnezia/amneziawg/awg0.conf
```

restart:

```bash
systemctl restart awg-quick@awg0
```

## Security

Private keys are stored in:

```text
/etc/amnezia/amneziawg/awg0.conf
/root/awg0-client.conf
```

Do not publish these files or commit them to Git.

Only public keys should be shared publicly.

## Disable VPN

```bash
systemctl disable --now awg-quick@awg0
```

The configuration files remain on disk.

## Upstream

This installer uses:

- `amnezia-vpn/amneziawg-tools`
- `amnezia-vpn/amneziawg-go`

## License

Add a `LICENSE` file if you want to explicitly define redistribution and modification terms for this repository.
