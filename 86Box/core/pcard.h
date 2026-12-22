/*
 * Promise caching VLB IDE controllers (DC4030VL, DC4030VL-1, DC4030VL-2,
 * EIDE4030Plus): the card itself. Runs the card's own firmware on an emulated
 * 80186 with a model of the gate array. No 86Box code in here; the PC side
 * and the disk images are callbacks. See ../DESIGN.md.
 */
#ifndef PCARD_H
#define PCARD_H
#include <stdint.h>
#include "cpu186.h"

#ifndef PCARD_HZ
#define PCARD_HZ      16000000 /* 80286-12 to -20 on the cards; the clock itself is not known */
#endif
#define PCARD_DRIVES  4
#define PCARD_TICK_MS 30       /* guess: the real tick isn't known */

/* Interrupt sources, as bits of port 14h. */
#define PSRC_DRIVE_XFER 0x001
#define PSRC_HOST_XFER  0x002
#define PSRC_HOST_CMD   0x004
#define PSRC_HOST_SRST  0x010
#define PSRC_DRIVE_IRQ0 0x020
#define PSRC_DRIVE_IRQ1 0x040
#define PSRC_TICK       0x080

typedef struct pcard_drive_cfg {
    uint32_t sectors; /* 0 = no drive */
    uint16_t cyls;    /* native CHS geometry reported by IDENTIFY */
    uint8_t  heads, spt;
    uint8_t  no_lba;  /* act as a drive without LBA */
    char     model[41], serial[21], fw[9];
} pcard_drive_cfg_t;

typedef struct pcard_cfg {
    const uint8_t *fw;        /* 32 KB code image (even/odd interleaved) */
    uint32_t       simm[2];   /* bytes in each RAM bank: 512 KB, 2 MB or 8 MB; second may be 0 */
    uint8_t        strap;     /* port 02h bits 6 and 7 */
    uint16_t       eeprom[64];
    pcard_drive_cfg_t drive[PCARD_DRIVES];

    void *ctx;
    int  (*read)(void *ctx, int drive, uint32_t lba, uint8_t *buf);        /* 0 = OK */
    int  (*write)(void *ctx, int drive, uint32_t lba, const uint8_t *buf); /* 0 = OK */
    void (*host_irq)(void *ctx, int irq, int level);
    void (*rom_seg)(void *ctx, uint16_t seg);  /* the firmware moved the option ROM */
    void (*eeprom_changed)(void *ctx, const uint16_t *data);
    void (*log)(void *ctx, int level, const char *line); /* 1 = commands, 2 = card ports too */
    int  log_level;
} pcard_cfg_t;

typedef struct pcard_drive {
    pcard_drive_cfg_t cfg;
    uint8_t           heads, spt; /* set by INITIALIZE DEVICE PARAMETERS */
} pcard_drive_t;

typedef struct pcard_chan {
    uint8_t  feat, cnt, sec, cl, ch, dh;
    uint8_t  status, error;
    uint8_t  ctl;
    uint8_t  cmd;
    uint8_t  dir; /* 0 = no data, 1 = drive to card, 2 = card to drive */
    uint16_t left;
    uint32_t lba;
    uint64_t ev; /* time of the next step, 0 = none */
    uint16_t pos;
    uint8_t  buf[512];
} pcard_chan_t;

typedef struct pcard {
    pcard_cfg_t   cfg;
    cpu186_t      cpu;
    uint8_t      *ram;
    uint32_t      ram_size;
    uint8_t       rom[32768];
    uint64_t      now;       /* card clocks since power-on */
    uint64_t      slice_end;
    int           running;

    /* Interrupts */
    uint16_t pend, mask;
    uint8_t  blocked, in_service;
    uint64_t tick_ev;

    /* RAM */
    uint16_t dram_cfg;
    uint8_t  bank;

    /* Host task file */
    uint8_t  hreg[8]; /* 1 features .. 6 drive/head, 7 command */
    uint8_t  herr;
    uint8_t  hstat;   /* last write to port 1Ah */
    uint8_t  hctl;    /* 3F6h */
    uint8_t  hirq;
    uint8_t  drdy;    /* port 1Ch */
    uint8_t  htime;   /* host timing register behind the 1F2h unlock */
    uint8_t  htime_open;
    uint8_t  hseq[4];
    uint32_t hlog;    /* last PC access logged */

    /* Host engine */
    uint16_t he_addr, he_next;
    uint8_t  he_mode; /* 0 idle, 8 card to host, 4 host to card */
    uint16_t he_pos;

    /* Drive engine */
    uint16_t de_addr;
    uint8_t  de_ctl;
    uint8_t  de_active;
    uint64_t de_ev;

    pcard_chan_t  chan[2];
    pcard_drive_t drive[PCARD_DRIVES];

    /* Configuration registers */
    uint8_t  sel, led, reg52, reg54, reg56, reg58;
    uint16_t rom_segment;
    int      irq_num;

    /* EEPROM */
    uint16_t ee[64];
    uint8_t  ee_cs, ee_sk, ee_do, ee_wen, ee_state, ee_bits, ee_dirty;
    uint32_t ee_shift;

    /* Statistics, for the tests */
    uint32_t n_drive_rd, n_drive_wr, n_drive_err, n_led;
} pcard_t;

pcard_t *pcard_new(const pcard_cfg_t *cfg);
void     pcard_free(pcard_t *p);
void     pcard_reset(pcard_t *p); /* bus reset: RAM and EEPROM keep their contents */
void     pcard_run(pcard_t *p, uint32_t clocks);

/* PC side. reg 0..7 = 1F0h..1F7h, 8 = 3F6h. */
uint8_t  pcard_host_inb(pcard_t *p, int reg);
void     pcard_host_outb(pcard_t *p, int reg, uint8_t v);
uint16_t pcard_host_inw(pcard_t *p);
void     pcard_host_outw(pcard_t *p, uint16_t v);

/* One line of CPU and gate array state, for logs. */
void pcard_describe(pcard_t *p, char *buf, int len);
uint8_t pcard_peek(pcard_t *p, uint32_t a);

#endif
