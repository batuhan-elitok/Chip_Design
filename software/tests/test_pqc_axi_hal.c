/*
 * Self-checking C11 unit test for software/include/pqc_axi_hal.h
 * Compile: gcc -std=c11 -O2 -Wall -Wextra -Werror -Wpedantic software/tests/test_pqc_axi_hal.c -o test_hal
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static uint32_t g_regs[32];

static uint32_t mock_read32(uintptr_t addr) {
    uint32_t idx = (uint32_t)(addr >> 2) & 31u;
    return g_regs[idx];
}

static void mock_write32(uintptr_t addr, uint32_t val) {
    uint32_t idx = (uint32_t)(addr >> 2) & 31u;
    g_regs[idx] = val;
}

#define PQC_MMIO_READ32(a)      mock_read32(a)
#define PQC_MMIO_WRITE32(a, v)  mock_write32((a), (v))

#include "../include/pqc_axi_hal.h"

int main(void) {
    const uintptr_t BASE = 0x0000u;

    /* 1. ML-KEM-1024 HAL checks */
    memset(g_regs, 0, sizeof(g_regs));
    assert(mlkem_probe(BASE) == PQC_ERR_BAD_VERSION);
    g_regs[MLKEM_REG_VERSION >> 2] = MLKEM_EXPECTED_VERSION;
    assert(mlkem_probe(BASE) == PQC_OK);

    /* Busy reject */
    g_regs[MLKEM_REG_STATUS >> 2] = MLKEM_STATUS_BUSY;
    assert(mlkem_start(BASE, MLKEM_OP_KEYGEN) == PQC_ERR_BUSY);

    /* Ready -> Start Encaps */
    g_regs[MLKEM_REG_STATUS >> 2] = MLKEM_STATUS_START_READY;
    assert(mlkem_start(BASE, MLKEM_OP_ENCAPS) == PQC_OK);
    assert(g_regs[MLKEM_REG_CTRL >> 2] == ((MLKEM_OP_ENCAPS << MLKEM_CTRL_OP_SHIFT) | MLKEM_CTRL_START));

    /* Done poll + IRQ clear */
    g_regs[MLKEM_REG_STATUS >> 2] = MLKEM_STATUS_START_READY | MLKEM_STATUS_DONE_STICKY;
    assert(mlkem_wait_done(BASE, 10u) == PQC_OK);
    mlkem_irq_clear(BASE);
    assert(g_regs[MLKEM_REG_IRQ_CLEAR >> 2] == 1u);

    /* Entropy fault detection + Abort Zeroize */
    g_regs[MLKEM_REG_STATUS >> 2] = MLKEM_STATUS_ENTROPY_FAULT;
    assert(mlkem_wait_done(BASE, 10u) == PQC_ERR_HW_FAULT);
    mlkem_abort_zeroize(BASE);
    assert(g_regs[MLKEM_REG_CTRL >> 2] == MLKEM_CTRL_ABORT_ZEROIZE);

    /* 2. ML-DSA-87 HAL checks */
    memset(g_regs, 0, sizeof(g_regs));
    assert(mldsa_probe(BASE) == PQC_ERR_BAD_VERSION);
    g_regs[MLDSA_REG_VERSION >> 2] = MLDSA_EXPECTED_VERSION;
    assert(mldsa_probe(BASE) == PQC_OK);

    assert(mldsa_set_lengths(BASE, 9u, 9000u) == PQC_ERR_INVALID_ARG);
    assert(mldsa_set_lengths(BASE, 9u, 41u) == PQC_OK);
    assert(g_regs[MLDSA_REG_LENGTHS >> 2] == ((41u << 8) | 9u));

    /* Fault latched blocks Sign, allows Zeroize */
    g_regs[MLDSA_REG_STATUS >> 2] = MLDSA_STATUS_READY | MLDSA_STATUS_FAULT_LATCHED;
    assert(mldsa_start(BASE, MLDSA_OP_SIGN, true, false) == PQC_ERR_HW_FAULT);
    assert(mldsa_start(BASE, MLDSA_OP_ZEROIZE, true, false) == PQC_OK);

    /* Clean Verify valid + tamper reject */
    g_regs[MLDSA_REG_STATUS >> 2] = MLDSA_STATUS_READY;
    assert(mldsa_start(BASE, MLDSA_OP_VERIFY, true, false) == PQC_OK);
    assert(g_regs[MLDSA_REG_CTRL >> 2] == ((MLDSA_OP_VERIFY << MLDSA_CTRL_OP_SHIFT) | MLDSA_CTRL_PURE_MODE | MLDSA_CTRL_START));

    g_regs[MLDSA_REG_STATUS >> 2] = MLDSA_STATUS_READY | MLDSA_STATUS_DONE_STICKY | MLDSA_STATUS_VERIFY_OK | MLDSA_STATUS_ZEROIZED;
    assert(mldsa_wait_done(BASE, 10u, true) == PQC_OK);

    g_regs[MLDSA_REG_STATUS >> 2] = MLDSA_STATUS_READY | MLDSA_STATUS_DONE_STICKY | MLDSA_STATUS_ZEROIZED;
    assert(mldsa_wait_done(BASE, 10u, true) == PQC_ERR_VERIFY_FAIL);

    mldsa_zeroize_req(BASE);
    assert(g_regs[MLDSA_REG_CTRL >> 2] == MLDSA_CTRL_ZEROIZE_REQ);

    printf("PASS test_pqc_axi_hal: ML-KEM-1024 & ML-DSA-87 C11 HAL verified!\n");
    return 0;
}
