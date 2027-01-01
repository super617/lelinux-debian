Raw logs from the first LED build and flash for Quectel Pi H1.

Commands:
  ./build-firmware.sh quectel-pi-h1
  qdl -s ufs -i . prog_firehose_Qcm6490_ddr.elf rawprogram0.xml

Final on-board verification:
  - factory-mode AT+LED*=? returns OK
  - six AT+LED{RED,GREEN,BLUE}{ON,OFF} regression cases passed
  - default LED state correct at boot

Detailed retest report: /tmp/led-retest2-report.md (temporary local file).
