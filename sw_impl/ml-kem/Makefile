CC ?= gcc
CFLAGS ?= -O3 -Wall -Wextra -std=c99
SO_CFLAGS = $(CFLAGS) -fPIC -shared

COMMON_DIR = common
KEM512_DIR = crypto_kem/ml-kem-512/clean
KEM768_DIR = crypto_kem/ml-kem-768/clean
KEM1024_DIR = crypto_kem/ml-kem-1024/clean

LIB512 = $(KEM512_DIR)/libml-kem-512_clean.a
LIB768 = $(KEM768_DIR)/libml-kem-768_clean.a
LIB1024 = $(KEM1024_DIR)/libml-kem-1024_clean.a

TARGET_SW_SO = libkem_runner.so
TARGET_HW_SO = libkem_runner_hw.so

.PHONY: all clean run run-hw test $(LIB512) $(LIB768) $(LIB1024)

all: $(TARGET_SW_SO) $(TARGET_HW_SO)

$(LIB512):
	$(MAKE) -C $(KEM512_DIR) EXTRAFLAGS="-fPIC"

$(LIB768):
	$(MAKE) -C $(KEM768_DIR) EXTRAFLAGS="-fPIC"

$(LIB1024):
	$(MAKE) -C $(KEM1024_DIR) EXTRAFLAGS="-fPIC"

$(TARGET_SW_SO): kem_runner.c $(LIB512) $(LIB768) $(LIB1024) $(COMMON_DIR)/fips202.c $(COMMON_DIR)/randombytes.c
	$(CC) $(SO_CFLAGS) -I$(COMMON_DIR) kem_runner.c \
		$(LIB512) $(LIB768) $(LIB1024) \
		$(COMMON_DIR)/fips202.c $(COMMON_DIR)/randombytes.c \
		-o $@

$(TARGET_HW_SO): kem_runner.c ntt_hook.c ntt_hw_512.c ntt_hw_768.c ntt_hw_1024.c \
                 $(LIB512) $(LIB768) $(LIB1024) $(COMMON_DIR)/fips202.c $(COMMON_DIR)/randombytes.c
	$(CC) $(SO_CFLAGS) -I$(COMMON_DIR) kem_runner.c \
		ntt_hook.c ntt_hw_512.c ntt_hw_768.c ntt_hw_1024.c \
		$(LIB512) $(LIB768) $(LIB1024) \
		$(COMMON_DIR)/fips202.c $(COMMON_DIR)/randombytes.c \
		-o $@

run: $(TARGET_SW_SO)
	python3 run_mlkem_acvp.py

run-hw: $(TARGET_HW_SO)
	python3 run_mlkem_hw_acvp.py

test: run

clean:
	rm -f $(TARGET_SW_SO) $(TARGET_HW_SO)
	$(MAKE) -C $(KEM512_DIR) clean
	$(MAKE) -C $(KEM768_DIR) clean
	$(MAKE) -C $(KEM1024_DIR) clean
