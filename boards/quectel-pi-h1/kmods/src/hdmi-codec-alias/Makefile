ifneq ($(KERNELRELEASE),)
obj-m := hdmi-codec-alias.o
else
KDIR ?= /lib/modules/$(shell uname -r)/build
PWD := $(shell pwd)
modules clean modules_install:
	$(MAKE) -C $(KDIR) M=$(PWD) ARCH=$(ARCH) CROSS_COMPILE=$(CROSS_COMPILE) $@
endif
