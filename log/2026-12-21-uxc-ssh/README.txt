UXC Ethernet SSH environment (2026-12-21)

Board: UXC (serial console /dev/ttyUSB0, USB-C free for DP)
OS: Debian 13 trixie, kernel 7.2.0-qcom-next-20260826
Ethernet: eth0, NetworkManager connection "Wired connection 1", DHCP
  IP: 192.168.3.114/24
  MAC: 84:58:44:33:34:55
  Gateway reachable: 192.168.3.1
SSH:
  package installed: openssh-server 1:10.0p1-7+deb13u4
  service: ssh enabled + active, listening on 0.0.0.0:22 / [::]:22
  user: p (uid 1000), password set to p
  groups: adm,sudo,audio,video,users,kvm,render,fastrpc,docker
  password login verified from host:
    sshpass -p p ssh -o StrictHostKeyChecking=no p@192.168.3.114
  password status: passwd -S p -> P (usable)

Persistence check: rebooted the board once; after reboot SSH returned at the
same 192.168.3.114 address, ssh active/enabled, password still usable.

Serial console fallback (if network broken):
  stty -F /dev/ttyUSB0 115200 raw -echo
  screen/picocom /dev/ttyUSB0 115200
  root login password: debian
