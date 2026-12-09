# opnsense-tailscale-pq

Tailscale 1.106.4 on OPNsense 26.7, built from the official source, to get the post-quantum hybrid WireGuard
handshake (ML-KEM-768) before the OPNsense repository ships 1.106.

> Independent project, not affiliated with or supported by Tailscale Inc., the OPNsense project or Deciso B.V.
> It is a temporary bridge. Once OPNsense publishes `tailscale` 1.106.x, the official package replaces this build
> on a normal update and nothing here is needed any more.

## Why

[Tailscale 1.106](https://tailscale.com/blog/pqc-key-exchange) adds ML-KEM-768 to the WireGuard handshake
(Noise IKhfs) against "harvest now, decrypt later". It is automatic, with no setting, but only between two nodes
that both run 1.106 or later. On 2026-12-09 the OPNsense 26.7 repository (and the FreeBSD package repositories)
still had 1.104.7_1, while the FreeBSD port `security/tailscale` was already at 1.106.4.

## What is here

| Path | What it does |
|---|---|
| `build.sh` | Downloads Go and the Tailscale 1.106.4 source (both checked by SHA-256, the source against the port's `distinfo`), builds `tailscale` and `tailscaled` with the port's options (cgo, `-tags xversion`, version stamps) and creates `tailscale-1.106.4.pkg` with the same file list, origin and dependency as the official package. |
| `files/tailscaled.in` | The rc.d script of the FreeBSD port, unchanged (identical to the one in 1.104.7_1). |
| `files/rc.conf.d-tailscaled.local` | Optional one-line local override for installs with **Disable SNAT** ticked in the plugin (see below). Not specific to 1.106. |

No binary is published here: build it yourself.

## Build

On a FreeBSD 15 / OPNsense 26.7 machine with a C compiler, preferably a lab VM and not the firewall itself, as a
normal user:

```sh
sh build.sh        # about 5 minutes on 2 vCPUs; result in /var/tmp/tsbuild/out/tailscale-1.106.4.pkg
```

## Install on the firewall

```sh
bectl create before-tailscale-1.106.4              # ZFS installs: a boot environment to go back to
pkg create -o /root tailscale                      # keeps the installed 1.104.7_1 as a package file
pkg add /var/tmp/tailscale-1.106.4.pkg             # "already installed, forced install" is expected
pkg set -y -A 1 tailscale                          # keep it marked as a dependency of os-tailscale
rm -rf /usr/local/share/licenses/tailscale-1.104.7_1
configctl tailscale restart
```

The package version is `1.106.4`, with no port revision. `pkg version -t` puts it above `1.104.7_1` and below
`1.106.4_1`, so `pkg upgrade` (and the OPNsense firmware update) leaves it alone today and replaces it with the
official package when that arrives. `pkg check -d` and `pkg upgrade -n` stay clean, and `os-tailscale` keeps its
dependency.

To go back: `pkg add -f /root/tailscale-1.104.7_1.pkg && configctl tailscale restart`, or boot the saved boot
environment. The way back was prepared but not exercised here.

## The "Disable SNAT" health warning

With **Disable SNAT** ticked, os-tailscale 1.4 sets `TS_DEBUG_NETSTACK_SUBNETS=0` (kernel forwarding, so the
packets reach the OPNsense rules with the 100.x source) but does not pass `--snat-subnet-routes=false`. Tailscale's
native FreeBSD router (already present in 1.104) then, in this mode and with SNAT still on, wants to add `nat-anchor "tailscale"`
and `anchor "tailscale"` to the main PF ruleset. It refuses to do so on OPNsense, because the ruleset references
tables, and shows this in `tailscale status`:

```
# Health check:
#     - ensuring PF anchor reference: refusing to reload main PF ruleset: it references table(s) ...
```

Nothing is changed in PF and forwarding works, but the warning stays. It is not caused by this build: it is
[opnsense/plugins#5878](https://github.com/opnsense/plugins/issues/5878), with the fix proposed in
[PR #5909](https://github.com/opnsense/plugins/pull/5909). Until the plugin is updated, the same effect comes
from a local file that no package owns:

```sh
cat files/rc.conf.d-tailscaled.local >> /usr/local/etc/rc.conf.d/tailscaled
configctl tailscale restart
tailscale debug prefs | grep NoSNAT      # "NoSNAT": true
```

After that, a node that is also an exit node shows a different, informational note ("snat-subnet-routes is
disabled while advertising as an exit node"). On OPNsense the outbound NAT rules do that job, so check that they
cover `100.64.0.0/10`.

If **Disable SNAT** is not ticked, subnet routing stays in userspace (netstack), PF is not involved and none of
this applies.

## Check that it works

```sh
tailscale version                      # 1.106.4
tailscale ping --tsmp <peer>           # a disco-only `tailscale ping` does not start a WireGuard session
tailscale status --verbose             # the peer line shows "hybrid-pq"
tailscale status --json | grep Protocol    # "Protocol": "wg-v1-ts-pqh-v1"
```

The peer must run 1.106 or later too; older peers fall back to the classical handshake. The `hybrid-pq` label
and the `Protocol` field exist from 1.106.4 on.

## Tested

OPNsense 26.7.11 (FreeBSD 15.1, amd64), os-tailscale 1.4, exit node plus one advertised /24 with Disable SNAT,
against Linux and Android peers on 1.106: direct connection, `hybrid-pq`. Built on an OPNsense 26.7.11 lab VM
(FreeBSD 15.1-RELEASE-p8) with Go 1.27.5.

The build is reproducible: built on 26.7.9 and again on 26.7.11, the two binaries came out identical.

```
SHA256 (tailscale)  = 65ae6693d20ec29d2577c822eec03327372b31757d9a97d26c158adeed3cc29c
SHA256 (tailscaled) = d595150a5e47c34922d182814146b17b23f1b4a03b48262e6c5fab4217904e2d
```

The `.pkg` file itself differs between runs (timestamps), so compare the binaries, not the package.

The lab VM, with this package installed, was then updated from 26.7.9 to 26.7.11 with `pkg upgrade`: 101 packages
were upgraded and `tailscale` stayed at 1.106.4.

## License

The files written for this repository are under the BSD 2-Clause license (`LICENSE`). `files/tailscaled.in`
comes from the FreeBSD ports tree. Tailscale itself is BSD 3-Clause.
