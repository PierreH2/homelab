# Beelink setup playbook — Ubuntu 26.04 LTS

## Network

Connect via Ethernet, then install and enable NetworkManager and connect to Wi-Fi:

```bash
sudo apt update
sudo apt install -y network-manager
sudo systemctl enable --now NetworkManager

# List nearby Wi-Fi networks
nmcli device wifi list

# Connect to Wi-Fi
sudo nmcli device wifi connect "WIFI_NAME" password "WIFI_PASSWORD"
```

When `nmcli device wifi list` returned no networks and the Intel AX200/AX201 Wi-Fi driver was in an error state, an electrical reset was performed: the Beelink was shut down, its power supply was unplugged, the power button was held for 20 seconds, then the power supply was reconnected and the machine was booted. Reference: [Beelink forum thread about missing Wi-Fi/Bluetooth on Linux](https://bbs.bee-link.com/d/11075-ser9-pro-no-wifibt-detected-in-bios-and-os).

## Tailscale

Install Tailscale and connect the Beelink to the tailnet:

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
tailscale status
```

Open the authentication URL printed by `tailscale up` to authorize the Beelink.
