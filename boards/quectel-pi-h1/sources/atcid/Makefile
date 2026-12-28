# Trimmed host-side build for development; packaging uses build.sh.
CC ?= aarch64-linux-gnu-gcc
CFLAGS ?= -O2 -Wall -Wextra -std=gnu11

all: atcid

atcid: atcid.c
	$(CC) $(CFLAGS) $< -o $@

clean:
	rm -f atcid
