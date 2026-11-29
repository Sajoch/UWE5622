# SPDX-License-Identifier: GPL-2.0
# Bluetooth: HCI over a tty on the SDIO link (/dev/ttyBT0).
obj-m := sprdbt_tty.o

ccflags-y += -I$(src)/../unisocwcn/include

sprdbt_tty-y := tty.o rfkill.o lpm.o woble.o alignment/sitm.o dump.o bt_init.o
