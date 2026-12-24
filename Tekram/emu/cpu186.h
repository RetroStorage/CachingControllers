/*
 * Small real-mode interpreter (80286 behaviour where it differs from an 80186)
 * for the Promise caching cards.
 * No on-chip peripherals; the only interrupts are NMI and divide error.
 */
#ifndef CPU186_H
#define CPU186_H
#include <stdint.h>

enum { C186_AX, C186_CX, C186_DX, C186_BX, C186_SP, C186_BP, C186_SI, C186_DI };
enum { C186_ES, C186_CS, C186_SS, C186_DS };

/* Reasons the CPU stopped (cpu186_t.stop). */
enum { C186_RUN = 0, C186_BADOP, C186_DIVERR, C186_HALT, C186_WILD };

typedef struct cpu186 {
    uint16_t r[8];  /* AX CX DX BX SP BP SI DI */
    uint16_t s[4];  /* ES CS SS DS */
    uint16_t ip;
    uint16_t op_ip; /* start of the current instruction, prefixes included */
    uint8_t  cf, pf, af, zf, sf, tf, iff, df, of;
    uint8_t  irq_line;      /* set by the owner; taken at the next instruction */
    uint8_t  nmi_block; /* an NMI blocks further ones until the next IRET, as on a 286 */
    uint8_t  stop;     /* one of C186_*: nothing runs until it is cleared */
    uint8_t  stop_div; /* stop at a divide error (else take vector 0) */
    uint8_t  intr;     /* 1 = irq_line is INTR: needs IF, vector from intack() */
    uint8_t  shadow;   /* STI, MOV SS, POP SS: one more instruction before INTR */
    uint8_t  ud;       /* 1 = unknown opcodes take vector 6 */
    uint8_t  is386;    /* 1 = 66h works in front of INS, OUTS and the flag instructions */
    uint8_t  wide;     /* 1, 2: inw or outw is the low or high half of a 32-bit INS or OUTS */
    int32_t  cycles;   /* left in this slice */

    void    *ctx;
    uint8_t  (*rb)(void *ctx, uint32_t a);
    uint16_t (*rw)(void *ctx, uint32_t a);
    void     (*wb)(void *ctx, uint32_t a, uint8_t v);
    void     (*ww)(void *ctx, uint32_t a, uint16_t v);
    uint8_t  (*inb)(void *ctx, uint16_t p);
    uint16_t (*inw)(void *ctx, uint16_t p);
    void     (*outb)(void *ctx, uint16_t p, uint8_t v);
    void     (*outw)(void *ctx, uint16_t p, uint16_t v);
    void     (*nmi_taken)(void *ctx);
    int      (*intack)(void *ctx);
} cpu186_t;

void     cpu186_reset(cpu186_t *c);
void     cpu186_step(cpu186_t *c); /* one instruction (or one slice of a REP) */
uint16_t cpu186_flags(const cpu186_t *c);

#endif
