# VPS Control Client

<p align="center">
  <img src="windows/assets/app_icons/glass-indigo.png" alt="VPS Control Client logo" width="104">
</p>

**A cross-platform VPN client for VPS Control Cloud.**

[Website](https://vps-control.cc) · [Development builds](../../actions) · [Russian documentation](README-RU.md)

VPS Control Client is designed to manage VPN profiles and connect to VPN services,
with an integrated VPS Control Cloud client portal. This repository contains the
client application sources only. The server-side VPS Control Cloud management
panel, user databases, private deployment configuration and production credentials
are not part of this repository.

## Platform status

| Platform | Source status | Distribution status |
|---|---|---|
| Windows x64 | v1.0.14 (startup and cabinet preferences) Build 73 | Experimental; CI and device acceptance pending |
| Linux amd64 | v1.0.12 Build 71 (active profile switching) | Experimental; CI and device acceptance pending |
| macOS | Existing client; source publication planned | Separate distribution |
| Android | Existing client; source publication planned | Separate distribution |
| iOS | Test client development; source publication planned | Not a public release |

## Features under development

- System VPN connection and profile management.
- Xray-compatible imports: JSON, links, subscriptions and QR images.
- Single-server and cascade profile support, including authored routing policies.
- Connection state, exit-country indication, traffic graphs and tray controls.
- Native client portal integration and guest access.
- Secure profile storage via platform secure storage.
- Network recovery and diagnostic reporting.

Support depends on the platform runtime, profile format and VPN protocol.
Device acceptance of all network paths, sleep/resume, reconnection, DNS and
other VPN interactions is still required.

## Getting started

See the platform-specific instructions:
- [Windows build](windows/README-RU.md)
- [Linux build](linux/README-RU.md)

The [Windows CI workflow](.github/workflows/desktop.yml) and [Linux CI workflow](.github/workflows/linux.yml) build test EXE and
DEB installers using pinned Flutter and GitHub Actions versions. Each runs on its platform source/workflow changes to main or on manual dispatch.
Test artifact upload is enabled by default; it can be disabled on manual runs.
Installers are downloadable by signed-in GitHub users and are not an official release. No CI job deploys to production or B2.

## Scope and safety

Do not install experimental builds on a computer that cannot tolerate temporary
network interruption. Windows uses a privileged Wintun/WFP backend, and Linux
uses a scoped system service. Neither is represented as independently audited.
Production infrastructure and private keys must not be added to this repository.
Use synthetic profiles and dedicated test servers for verification.

## Licensing

The project source is published for review and transparency. A project-wide
license has not yet been selected; this repository does not currently grant
an additional blanket redistribution license. Third-party dependencies and
runtimes retain their respective licenses. No third-party runtime binaries
are bundled in the source tree. Consult the dependency notices and the upstream
licenses before redistributing any built installer.
