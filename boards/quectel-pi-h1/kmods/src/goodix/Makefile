ifneq ($(KERNELRELEASE),)
obj-m := goodix_ts.o
goodix_ts-y := goodix.o goodix_fwupload.o
else
DIR := $(shell pwd)
modules clean modules_install:
	$(MAKE) ARCH=$(ARCH) CROSS_COMPILE=$(CROSS_COMPILE) -C $(KDIR) M=$(DIR) $@
endif
