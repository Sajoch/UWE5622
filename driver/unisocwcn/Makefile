# SPDX-License-Identifier: GPL-2.0
# WCN core: SDIO bus, chip power-up and firmware download, shared by
# WLAN (sprdwl_ng) and Bluetooth (sprdbt_tty).
obj-m := uwe5622_bsp_sdio.o

ccflags-y += -I$(src)/../tty-sdio -I$(src)/include -I$(src)/platform

uwe5622_bsp_sdio-y := \
	wcn_bus.o \
	platform/wcn_boot.o \
	platform/wcn_dump.o \
	platform/bufring.o \
	platform/wcn_txrx.o \
	platform/wcn_op.o \
	platform/wcn_parn_parser.o \
	platform/rdc_debug.o \
	platform/wcn_log.o \
	platform/wcn_misc.o \
	platform/wcn_procfs.o \
	platform/loopcheck.o \
	platform/wcn_swd_dp.o \
	sdio/sdiohal_main.o \
	sdio/sdiohal_common.o \
	sdio/sdiohal_tx.o \
	sdio/sdiohal_rx.o \
	sdio/sdio_v3.o \
	sdio/sdiohal_ctl.o \
	sleep/sdio_int.o \
	sleep/slp_mgr.o \
	sleep/slp_sdio.o \
	sleep/slp_test.o \
	platform/mem_pd_mgr.o
