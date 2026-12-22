/*
 * Tekram "Green Cache" caching IDE controllers (TRM600C / BA69C10 / ST300ALI):
 * gate array, EEPROM and drives, as the firmware sees them.
 */
#ifndef TCARD_H
#define TCARD_H
#include <stdint.h>
#include "cpu186.h"

#define TCARD_HZ      20000000
#define TCARD_TICK_US 62500 /* 16 ticks a second */

enum { TC_TRM600C, TC_BA69C10, TC_ST300ALI };

typedef struct {
    uint32_t sectors; /* 0 = no drive */
    uint16_t cyls;
    uint8_t  heads, spt;
    int      no_lba;
    char     model[41], serial[21], fw[9];
} tdrive_cfg_t;

typedef struct {
    int            chip;
    const uint8_t *rom; /* 64 KB */
    uint32_t       dram_pages; /* bank 0, in sectors */
    uint32_t       dram_pages2;
    uint16_t       eeprom[64];
    tdrive_cfg_t   drive[4]; /* 0/1 channel 0, 2/3 channel 1 */
    void          *ctx;
    int (*read)(void *ctx, int drive, uint32_t lba, uint8_t *buf);
    int (*write)(void *ctx, int drive, uint32_t lba, const uint8_t *buf);
    void (*host_irq)(void *ctx, int level);
    void (*log)(void *ctx, int level, const char *line);
    int log_level;
} tcard_cfg_t;

typedef struct {
    uint8_t  feat, error, cnt, sec, cl, ch, dh, status, ctl, cmd, irq;
    uint32_t lba, left;
    int      pos, dir;
    uint64_t ev;
    uint8_t  buf[512];
} tchan_t;

typedef struct tcard {
    tcard_cfg_t cfg;
    cpu186_t    cpu;
    uint64_t    now, slice_end;
    int         running;
    uint8_t     rom[65536];
    uint8_t     ram[0x100000];
    uint8_t    *dram;

    uint8_t  pend; /* 1 host command or reset, 2 tick */
    uint64_t tick_ev;
    uint8_t  map81, map80, ctl, hsr; /* FC81, FC80, FCB0, FCC0 */
    uint16_t page, col, refresh;
    uint8_t  done;
    uint8_t  sleep;
    uint8_t  eng; /* 1 card to host, 2 host to card, 3 drive to card, 4 card to drive */
    int      eng_ch;
    uint64_t eng_ev;

    uint8_t  hreg[8], herr, hstat, hctl, hirq;
    uint32_t hlog;

    tchan_t chan[2];
    struct {
        uint8_t heads, spt;
    } geo[4];

    uint16_t ee[64];
    uint8_t  ee_cs, ee_sk, ee_do, ee_wen, ee_state, ee_bits;
    uint32_t ee_shift, ee_writes;

    uint32_t n_rd, n_wr, n_err;
} tcard_t;

tcard_t *tcard_new(const tcard_cfg_t *cfg);
void     tcard_reset(tcard_t *t);
void     tcard_run(tcard_t *t, uint32_t clocks);
uint8_t  tcard_inb(tcard_t *t, int reg); /* 0..7 = 1F0h..1F7h, 8 = 3F6h */
void     tcard_outb(tcard_t *t, int reg, uint8_t v);
uint16_t tcard_inw(tcard_t *t);
void     tcard_outw(tcard_t *t, uint16_t v);
void     tcard_describe(tcard_t *t, char *buf, int len);
#endif
