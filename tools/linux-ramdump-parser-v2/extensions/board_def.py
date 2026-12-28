# QCS6490 / QCM6490 / SC7280 platform board definitions for
# linux-ramdump-parser-v2.
#
# Addresses from the upstream qcom 6.6 DTS:
#   arch/arm64/boot/dts/qcom/sc7280.dtsi
#     smem_mem: memory@80900000 reg = <0x0 0x80900000 0x0 0x200000>
#   arch/arm64/boot/dts/qcom/qcm6490-idp.dts
#     qcom,msm-id = <497 ...>, <498 ...>, <475 ...>, <515 ...>
#     socid 475 = QCM6490, 497/498 = SC7280/SC7280P, 515 = QCM6490 rev2
# DDR starts at 0x80000000.

from boards import Board


class BoardQCS6490(Board):
    """QCS6490 / QCM6490 (sc7280 family), arm64, Linux 6.6+."""

    def __init__(self):
        super(BoardQCS6490, self).__init__()
        self.socid = 475
        self.board_num = '6490'
        self.cpu = 'ARM64'
        self.ram_start = 0x80000000
        self.imem_start = 0x14680000
        self.smem_addr = 0x80900000
        self.phys_offset = 0x80000000
        self.wdog_addr = None
        self.imem_file_name = 'OCIMEM.BIN'


class BoardSC7280(Board):
    """SC7280 family (compatible socids 497/498/515)."""

    def __init__(self):
        super(BoardSC7280, self).__init__()
        self.socid = 497
        self.board_num = 7280
        self.cpu = 'ARM64'
        self.ram_start = 0x80000000
        self.imem_start = 0x14680000
        self.smem_addr = 0x80900000
        self.phys_offset = 0x80000000
        self.wdog_addr = None
        self.imem_file_name = 'OCIMEM.BIN'


# Instantiate to register with the boards list (Board.__init__ registers).
BoardQCS6490()
BoardSC7280()
