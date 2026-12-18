# XCP-ng hardware feedback

Tell us how XCP-ng runs on your hardware: what works, and what does not. One issue per machine.

## How to report

1. On the machine, as root, get and run the collection script:

   ```sh
   curl -fsSLO https://raw.githubusercontent.com/xcp-ng/xcp-hardware-compat/master/xcpng-hwreport.sh
   sh xcpng-hwreport.sh
   ```

   Run it on XCP-ng itself. If the installer failed, boot any Linux live system on the machine and
   run it there. It takes a few seconds and writes `xcpng-hwreport-<date>.tar.gz` (or `.zip`) in the
   current directory.

2. [Open a hardware report](../../issues/new/choose) and attach the archive.

## What the script collects

It only reads, needs no network and installs nothing. It writes a summary of the machine (model,
firmware, boot mode, CPU, memory, and on XCP-ng the Xen and kernel packages), the PCI devices and
their drivers, the network and storage devices, the kernel log, and on XCP-ng the Xen information,
the Xen log and the package list. Run from the installer shell, it adds the installer log.

Serial numbers, UUIDs, asset tags, MAC and IP addresses, WWNs and the hostname are left out or
replaced. Logs can still hold other details, so look at the files before you attach the archive.
