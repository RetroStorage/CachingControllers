/*
 * ATronics VL-CACHE (DTC 2177A): 80188, IDEC-2020L, 32 KB RAM, 32 KB ROM,
 * 93C46 and drives, as the firmware sees them.
 */
#ifndef ACARD_H
#define ACARD_H
#include <stdint.h>
#include "cpu186.h"

/* The interpreter counts about half the clocks a real 80188 needs: 12 MHz are counted as 6. */
#define ACARD_HZ    6000000
#define ACARD_TICK  (65536 * 4 / 2) /* timer 2 at its longest period: 21.8 ms */

typedef struct {
    uint32_t sectors; /* 0 = no drive */
    uint16_t cyls;
    uint8_t  heads, spt;
    int      no_lba;
    char     model[41], serial[21], fw[9];
} adrive_cfg_t;

typedef struct {
    const uint8_t *rom; /* 32 KB */
    uint32_t       pages[2]; /* the two banks, in sectors: 0x400, 0x1000 or 0x4000; 0 = empty */
    uint16_t       eeprom[64];
    adrive_cfg_t   drive[4]; /* 0/1 bus 1, 2/3 bus 2 */
    void          *ctx;
    int (*read)(void *ctx, int drive, uint32_t lba, uint8_t *buf);
    int (*write)(void *ctx, int drive, uint32_t lba, const uint8_t *buf);
    void (*host_irq)(void *ctx, int level);
    void (*log)(void *ctx, int level, const char *line);
    int log_level;
    int err_drq; /* a drive sets DRQ too when a sector can't be read */
} acard_cfg_t;

typedef struct {
    uint8_t  feat, error, cnt, sec, cl, ch, dh, status, ctl, cmd, irq;
    uint32_t lba, left;
    int      pos, dir;
    uint64_t ev;
    uint8_t  buf[512];
} achan_t;

typedef struct acard {
    acard_cfg_t cfg;
    cpu186_t    cpu;
    uint64_t    now, slice_end;
    int         running;
    uint8_t     rom[32768];
    uint8_t     ram[32768];
    uint8_t    *dram[2];

    /* 80188 */
    uint8_t  irq_req, irq_srv, irq_mask; /* bit 0 timer, 4 INT0, 5 INT1 */
    uint64_t tick_ev;

    /* IDEC-2020L */
    uint8_t  c[16]; /* C000h-C009h */
    uint16_t page, col;
    uint8_t  done, open; /* open: the CPU's part of a page isn't closed yet */
    uint8_t  eng; /* 1 card to PC, 2 PC to card, 3 drive to card, 4 card to drive */
    int      eng_ch;
    uint64_t eng_ev;
    uint32_t violations; /* things the original firmware never does */

    uint8_t  hreg[8], hstat, hctl, hirq;
    uint32_t hlog;

    achan_t chan[2];
    struct {
        uint8_t heads, spt;
    } geo[4];

    uint16_t ee[64];
    uint8_t  ee_cs, ee_sk, ee_do, ee_wen, ee_state, ee_bits;
    uint32_t ee_shift, ee_writes;

    uint32_t n_rd, n_wr, n_err;
} acard_t;

acard_t *acard_new(const acard_cfg_t *cfg);
void     acard_reset(acard_t *t);
void     acard_run(acard_t *t, uint32_t clocks);
uint8_t  acard_inb(acard_t *t, int reg); /* 1..7 = 1F1h..1F7h, 8 = 3F6h */
void     acard_outb(acard_t *t, int reg, uint8_t v);
uint16_t acard_inw(acard_t *t);
void     acard_outw(acard_t *t, uint16_t v);
uint32_t acard_ind(acard_t *t);
void     acard_outd(acard_t *t, uint32_t v);
void     acard_describe(acard_t *t, char *buf, int len);
#endif
