/*
 * pqc_axi_hal.h — Single-header C99/C11 Hardware Abstraction Layer (HAL)
 * for NIST FIPS 203 ML-KEM-1024 (mlkem_axi_wrapper) and
 * NIST FIPS 204 ML-DSA-87 (mldsa87_axi_wrapper) AXI4-Lite + AXI4-Stream cores.
 *
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef PQC_AXI_HAL_H
#define PQC_AXI_HAL_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Optional user override for custom MMIO barriers or unit-test register mocks */
#ifndef PQC_MMIO_READ32
#define PQC_MMIO_READ32(addr)        (*(volatile const uint32_t *)(uintptr_t)(addr))
#endif

#ifndef PQC_MMIO_WRITE32
#define PQC_MMIO_WRITE32(addr, val)  (*(volatile uint32_t *)(uintptr_t)(addr) = (uint32_t)(val))
#endif

/* ============================================================================
 * PolyCrypto — ML-KEM-1024 (FIPS 203) AXI4-Lite Register Map
 * ============================================================================ */
#define MLKEM_REG_CTRL               0x00u
#define MLKEM_REG_STATUS             0x04u
#define MLKEM_REG_IRQ_CLEAR          0x08u
#define MLKEM_REG_VERSION            0x0Cu

#define MLKEM_EXPECTED_VERSION       0x02031024u

#define MLKEM_CTRL_START             (1u << 0)
#define MLKEM_CTRL_ABORT_ZEROIZE     (1u << 1)
#define MLKEM_CTRL_OP_SHIFT          2u
#define MLKEM_CTRL_OP_MASK           (3u << MLKEM_CTRL_OP_SHIFT)

#define MLKEM_OP_KEYGEN              0u
#define MLKEM_OP_ENCAPS              1u
#define MLKEM_OP_DECAPS              2u
#define MLKEM_OP_ZEROIZE             3u

#define MLKEM_STATUS_START_READY     (1u << 0)
#define MLKEM_STATUS_BUSY            (1u << 1)
#define MLKEM_STATUS_DONE_STICKY     (1u << 2)
#define MLKEM_STATUS_ERROR_STICKY    (1u << 3)
#define MLKEM_STATUS_TIMEOUT_FAULT   (1u << 4)
#define MLKEM_STATUS_ENTROPY_FAULT   (1u << 5)
#define MLKEM_STATUS_TEST_DET_MODE   (1u << 6)

#define MLKEM_EK_BYTES               1568u
#define MLKEM_DK_BYTES               3168u
#define MLKEM_CT_BYTES               1568u
#define MLKEM_SS_BYTES               32u

/* ============================================================================
 * ML-DSA-87 (FIPS 204) AXI4-Lite Register Map
 * ============================================================================ */
#define MLDSA_REG_CTRL               0x00u
#define MLDSA_REG_STATUS             0x04u
#define MLDSA_REG_LENGTHS            0x08u
#define MLDSA_REG_IRQ_CLEAR          0x0Cu
#define MLDSA_REG_VERSION            0x10u

#define MLDSA_EXPECTED_VERSION       0x02040087u

#define MLDSA_CTRL_START             (1u << 0)
#define MLDSA_CTRL_ZEROIZE_REQ       (1u << 1)
#define MLDSA_CTRL_OP_SHIFT          2u
#define MLDSA_CTRL_OP_MASK           (3u << MLDSA_CTRL_OP_SHIFT)
#define MLDSA_CTRL_PURE_MODE         (1u << 4)
#define MLDSA_CTRL_SIGN_DET          (1u << 5)

#define MLDSA_OP_KEYGEN              0u
#define MLDSA_OP_SIGN                1u
#define MLDSA_OP_VERIFY              2u
#define MLDSA_OP_ZEROIZE             3u

#define MLDSA_STATUS_READY           (1u << 0)
#define MLDSA_STATUS_BUSY            (1u << 1)
#define MLDSA_STATUS_DONE_STICKY     (1u << 2)
#define MLDSA_STATUS_VERIFY_OK       (1u << 3)
#define MLDSA_STATUS_ZEROIZED        (1u << 4)
#define MLDSA_STATUS_FAULT_LATCHED   (1u << 5)
#define MLDSA_STATUS_TEST_DET_MODE   (1u << 6)

#define MLDSA_PK_BYTES               2592u
#define MLDSA_SK_BYTES               4896u
#define MLDSA_SIG_BYTES              4627u
#define MLDSA_MAX_CTX_BYTES          255u
#define MLDSA_MAX_MSG_BYTES          8191u

typedef enum {
    PQC_OK               = 0,
    PQC_ERR_BAD_VERSION  = -1,
    PQC_ERR_BUSY         = -2,
    PQC_ERR_INVALID_ARG  = -3,
    PQC_ERR_TIMEOUT      = -4,
    PQC_ERR_HW_FAULT     = -5,
    PQC_ERR_VERIFY_FAIL  = -6
} pqc_status_t;

/* ----------------------------------------------------------------------------
 * ML-KEM-1024 Inline Helpers
 * ---------------------------------------------------------------------------- */
static inline pqc_status_t mlkem_probe(uintptr_t base) {
    return (PQC_MMIO_READ32(base + MLKEM_REG_VERSION) == MLKEM_EXPECTED_VERSION)
               ? PQC_OK
               : PQC_ERR_BAD_VERSION;
}

static inline uint32_t mlkem_status(uintptr_t base) {
    return PQC_MMIO_READ32(base + MLKEM_REG_STATUS);
}

static inline void mlkem_irq_clear(uintptr_t base) {
    PQC_MMIO_WRITE32(base + MLKEM_REG_IRQ_CLEAR, 1u);
}

static inline pqc_status_t mlkem_start(uintptr_t base, uint32_t op) {
    if (op > MLKEM_OP_ZEROIZE) {
        return PQC_ERR_INVALID_ARG;
    }
    uint32_t st = mlkem_status(base);
    if ((st & MLKEM_STATUS_BUSY) || !(st & MLKEM_STATUS_START_READY)) {
        return PQC_ERR_BUSY;
    }
    PQC_MMIO_WRITE32(base + MLKEM_REG_CTRL, ((op & 3u) << MLKEM_CTRL_OP_SHIFT) | MLKEM_CTRL_START);
    return PQC_OK;
}

static inline void mlkem_abort_zeroize(uintptr_t base) {
    PQC_MMIO_WRITE32(base + MLKEM_REG_CTRL, MLKEM_CTRL_ABORT_ZEROIZE);
}

static inline pqc_status_t mlkem_wait_done(uintptr_t base, uint32_t max_polls) {
    for (uint32_t i = 0u; i < max_polls; ++i) {
        uint32_t st = mlkem_status(base);
        if (st & (MLKEM_STATUS_ERROR_STICKY | MLKEM_STATUS_TIMEOUT_FAULT | MLKEM_STATUS_ENTROPY_FAULT)) {
            return PQC_ERR_HW_FAULT;
        }
        if (st & MLKEM_STATUS_DONE_STICKY) {
            return PQC_OK;
        }
    }
    return PQC_ERR_TIMEOUT;
}

/* ----------------------------------------------------------------------------
 * ML-DSA-87 Inline Helpers
 * ---------------------------------------------------------------------------- */
static inline pqc_status_t mldsa_probe(uintptr_t base) {
    return (PQC_MMIO_READ32(base + MLDSA_REG_VERSION) == MLDSA_EXPECTED_VERSION)
               ? PQC_OK
               : PQC_ERR_BAD_VERSION;
}

static inline uint32_t mldsa_status(uintptr_t base) {
    return PQC_MMIO_READ32(base + MLDSA_REG_STATUS);
}

static inline void mldsa_irq_clear(uintptr_t base) {
    PQC_MMIO_WRITE32(base + MLDSA_REG_IRQ_CLEAR, 1u);
}

static inline void mldsa_zeroize_req(uintptr_t base) {
    PQC_MMIO_WRITE32(base + MLDSA_REG_CTRL, MLDSA_CTRL_ZEROIZE_REQ);
}

static inline pqc_status_t mldsa_set_lengths(uintptr_t base, uint8_t ctx_len, uint16_t msg_len) {
    if (msg_len > MLDSA_MAX_MSG_BYTES) {
        return PQC_ERR_INVALID_ARG;
    }
    uint32_t packed = ((uint32_t)(msg_len & 0x1FFFu) << 8) | (uint32_t)ctx_len;
    PQC_MMIO_WRITE32(base + MLDSA_REG_LENGTHS, packed);
    return PQC_OK;
}

static inline pqc_status_t mldsa_start(uintptr_t base, uint32_t op, bool pure_mode, bool deterministic) {
    if (op > MLDSA_OP_ZEROIZE) {
        return PQC_ERR_INVALID_ARG;
    }
    uint32_t st = mldsa_status(base);
    if ((st & MLDSA_STATUS_BUSY) || !(st & MLDSA_STATUS_READY)) {
        return PQC_ERR_BUSY;
    }
    if ((st & MLDSA_STATUS_FAULT_LATCHED) && (op != MLDSA_OP_ZEROIZE)) {
        return PQC_ERR_HW_FAULT;
    }
    uint32_t ctrl = ((op & 3u) << MLDSA_CTRL_OP_SHIFT) | MLDSA_CTRL_START;
    if (pure_mode) {
        ctrl |= MLDSA_CTRL_PURE_MODE;
    }
    if (deterministic) {
        ctrl |= MLDSA_CTRL_SIGN_DET;
    }
    PQC_MMIO_WRITE32(base + MLDSA_REG_CTRL, ctrl);
    return PQC_OK;
}

static inline pqc_status_t mldsa_wait_done(uintptr_t base, uint32_t max_polls, bool check_verify) {
    for (uint32_t i = 0u; i < max_polls; ++i) {
        uint32_t st = mldsa_status(base);
        if (st & MLDSA_STATUS_FAULT_LATCHED) {
            return PQC_ERR_HW_FAULT;
        }
        if (st & MLDSA_STATUS_DONE_STICKY) {
            if (check_verify && !(st & MLDSA_STATUS_VERIFY_OK)) {
                return PQC_ERR_VERIFY_FAIL;
            }
            return PQC_OK;
        }
    }
    return PQC_ERR_TIMEOUT;
}

#ifdef __cplusplus
}
#endif

#endif /* PQC_AXI_HAL_H */
