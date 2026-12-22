/*
 * 86Box    A hypervisor and IBM PC system emulator that specializes in
 *          running old operating systems and software designed for IBM
 *          PC systems and compatibles from 1981 through fairly recent
 *          system designs based on the PCI bus.
 *
 *          This file is part of the 86Box distribution.
 *
 *          Promise DC4030VL, DC4030VL-1, DC4030VL-2 and EIDE4030Plus
 *          caching VLB IDE controllers.
 *
 *          The card's own firmware runs on an emulated on-card CPU
 *          (promise_cpu186.c, promise_pcard.c). This file connects that to
 *          the PC bus, the option ROM and the hard disk images. The register
 *          model was worked out from the firmware and the option ROM, not
 *          from documentation or a real card.
 */
#include <inttypes.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "promise_pcard.h" /* before cpu.h: that one defines macros called cycles and nmi */
#define HAVE_STDARG_H
#include <86box/86box.h>
#include "cpu.h"
#include <86box/device.h>
#include <86box/timer.h>
#include <86box/io.h>
#include <86box/mem.h>
#include <86box/rom.h>
#include <86box/pic.h>
#include <86box/nvr.h>
#include <86box/path.h>
#include <86box/plat.h>
#include <86box/ui.h>
#include <86box/hdc.h>
#include <86box/hdc_ide.h>
#include <86box/hdd.h>
#include <86box/video.h>

#define SLICE_US    25.0   /* the card runs at least this often */
#define BIOS_SIZE   0x4000
#define EEPROM_FILE "promise_cache.nvr"

typedef struct promise_cache_t {
    pcard_t      *card;
    pc_timer_t    timer;
    rom_t         bios;
    uint8_t       fw[32768];
    int           bios_ok;
    int           busy;      /* running the card: don't start again from a timer */
    uint64_t      last_tsc;
    double        owed;      /* card clocks not run yet */
    uint16_t      base;
    int8_t        hdd_num[PCARD_DRIVES];
    int           log_level;
    FILE         *log;
} promise_cache_t;

static void
promise_cache_msg(promise_cache_t *dev, const char *fmt, ...)
{
    char    line[320];
    va_list ap;

    va_start(ap, fmt);
    vsnprintf(line, sizeof(line), fmt, ap);
    va_end(ap);
    pclog("Promise cache: %s\n", line);
    if (dev->log) {
        fprintf(dev->log, "%s\n", line);
        fflush(dev->log);
    }
}

/* ---- Callbacks from the card -------------------------------------------- */

static int
promise_cache_disk_read(void *ctx, int drive, uint32_t lba, uint8_t *buf)
{
    const promise_cache_t *dev = (promise_cache_t *) ctx;

    ui_sb_update_icon(SB_HDD | HDD_BUS_IDE, 1);
    return hdd_image_read_ex((uint8_t) dev->hdd_num[drive], lba, 1, buf) < 0;
}

static int
promise_cache_disk_write(void *ctx, int drive, uint32_t lba, const uint8_t *buf)
{
    const promise_cache_t *dev = (promise_cache_t *) ctx;

    ui_sb_update_icon_write(SB_HDD | HDD_BUS_IDE, 1);
    return hdd_image_write_ex((uint8_t) dev->hdd_num[drive], lba, 1, (uint8_t *) buf) < 0;
}

static void
promise_cache_irq(UNUSED(void *ctx), int irq, int level)
{
    if (level)
        picint(1 << irq);
    else
        picintc(1 << irq);
}

static void
promise_cache_rom_seg(void *ctx, uint16_t seg)
{
    promise_cache_t *dev = (promise_cache_t *) ctx;

    if (dev->bios_ok)
        mem_mapping_set_addr(&dev->bios.mapping, (uint32_t) seg << 4, BIOS_SIZE);
}

/* The top 128 bytes of the ROM window are RAM: BIOS V4.44 keeps the old INT 13h
   vector and the drive tables there (DFF8:0000) with ordinary writes. The size
   and which cards have it are guessed; it uses 3F80h to 3FB9h. */
static void
promise_cache_rom_write(uint32_t addr, uint8_t val, void *priv)
{
    rom_t *rom = (rom_t *) priv;

    addr &= rom->mask;
    if (addr >= (BIOS_SIZE - 128))
        rom->rom[addr] = val;
}

static void
promise_cache_rom_writew(uint32_t addr, uint16_t val, void *priv)
{
    promise_cache_rom_write(addr, (uint8_t) val, priv);
    promise_cache_rom_write(addr + 1, (uint8_t) (val >> 8), priv);
}

static void
promise_cache_rom_writel(uint32_t addr, uint32_t val, void *priv)
{
    promise_cache_rom_writew(addr, (uint16_t) val, priv);
    promise_cache_rom_writew(addr + 2, (uint16_t) (val >> 16), priv);
}

static void
promise_cache_eeprom(UNUSED(void *ctx), const uint16_t *ee)
{
    FILE *f = nvr_fopen(EEPROM_FILE, "wb");

    if (f != NULL) {
        for (int i = 0; i < 64; i++) {
            fputc(ee[i] & 0xff, f);
            fputc(ee[i] >> 8, f);
        }
        fclose(f);
    }
}

static void
promise_cache_card_log(void *ctx, int level, const char *line)
{
    promise_cache_t *dev = (promise_cache_t *) ctx;

    if (level == 0)
        promise_cache_msg(dev, "%s", line);
    else if (dev->log && dev->card)
        fprintf(dev->log, "[%12.3f ms] %s\n", (double) dev->card->now / (PCARD_HZ / 1000.0), line);
    if ((level == 1) && dev->log)
        fflush(dev->log);
}

/* ---- Time --------------------------------------------------------------- */

/* Bring the card up to the PC's present. */
static void
promise_cache_sync(promise_cache_t *dev)
{
    uint64_t now;

    if (dev->busy)
        return;
    dev->busy = 1;
    now       = (uint64_t) tsc;
    if (now > dev->last_tsc) {
        dev->owed += (double) (now - dev->last_tsc) * PCARD_HZ / cpuclock;
        if (dev->owed > PCARD_HZ / 50) /* the clock jumped: don't stall the PC */
            dev->owed = PCARD_HZ / 50;
        if (dev->owed >= 1.0) {
            uint32_t n = (uint32_t) dev->owed;
            uint64_t t = dev->card->now;

            pcard_run(dev->card, n);
            dev->owed -= (double) (dev->card->now - t); /* the last instruction may overshoot */
        }
    }
    dev->last_tsc = now;
    dev->busy     = 0;
}

static void
promise_cache_timer(void *priv)
{
    promise_cache_t *dev = (promise_cache_t *) priv;

    timer_advance_u64(&dev->timer, (uint64_t) (SLICE_US * (double) TIMER_USEC));
    promise_cache_sync(dev);
}

/* ---- PC bus ------------------------------------------------------------- */

static void
promise_cache_catch_up(promise_cache_t *dev)
{
    update_tsc();
    promise_cache_sync(dev);
}

static int
promise_cache_reg(const promise_cache_t *dev, uint16_t port)
{
    return (port == dev->base + 0x206) ? 8 : (port & 7);
}

static uint8_t
promise_cache_inb(uint16_t port, void *priv)
{
    promise_cache_t *dev = (promise_cache_t *) priv;

    promise_cache_catch_up(dev);
    return pcard_host_inb(dev->card, promise_cache_reg(dev, port));
}

static void
promise_cache_outb(uint16_t port, uint8_t val, void *priv)
{
    promise_cache_t *dev = (promise_cache_t *) priv;

    promise_cache_catch_up(dev);
    pcard_host_outb(dev->card, promise_cache_reg(dev, port), val);
}

/* Word handlers cover all eight ports: with only a byte handler on 1F1h, 86Box
   would merge it into every word read of the data port. */
static uint16_t
promise_cache_inw(uint16_t port, void *priv)
{
    promise_cache_t *dev = (promise_cache_t *) priv;

    if (port != dev->base)
        return (uint16_t) (promise_cache_inb(port, priv) | (promise_cache_inb(port + 1, priv) << 8));
    promise_cache_catch_up(dev);
    return pcard_host_inw(dev->card);
}

static void
promise_cache_outw(uint16_t port, uint16_t val, void *priv)
{
    promise_cache_t *dev = (promise_cache_t *) priv;

    if (port != dev->base) {
        promise_cache_outb(port, (uint8_t) val, priv);
        promise_cache_outb(port + 1, (uint8_t) (val >> 8), priv);
        return;
    }
    promise_cache_catch_up(dev);
    pcard_host_outw(dev->card, val);
}

static uint32_t
promise_cache_inl(uint16_t port, void *priv)
{
    const promise_cache_t *dev = (promise_cache_t *) priv;
    uint32_t ret = promise_cache_inw(port, priv);

    return ret | ((uint32_t) promise_cache_inw(port + ((port == dev->base) ? 0 : 2), priv) << 16);
}

static void
promise_cache_outl(uint16_t port, uint32_t val, void *priv)
{
    const promise_cache_t *dev = (promise_cache_t *) priv;

    promise_cache_outw(port, (uint16_t) val, priv);
    promise_cache_outw(port + ((port == dev->base) ? 0 : 2), (uint16_t) (val >> 16), priv);
}

/* ---- Set-up ------------------------------------------------------------- */

/* The last "size" bytes of a file: code sits at the top of larger chips. */
static int
promise_cache_load(const char *fn, uint8_t *buf, long size)
{
    FILE *f;
    long  len;
    int   ok = 0;

    if ((fn == NULL) || (fn[0] == '\0'))
        return 0;
    if (path_abs((char *) fn))
        f = plat_fopen(fn, "rb");
    else { /* relative to the VM */
        char path[2048];

        path_append_filename(path, usr_path, fn);
        f = plat_fopen(path, "rb");
    }
    if (f == NULL)
        f = rom_fopen(fn, "rb");
    if (f == NULL)
        return 0;
    fseek(f, 0, SEEK_END);
    len = ftell(f);
    if (len >= size) {
        fseek(f, len - size, SEEK_SET);
        ok = fread(buf, 1, size, f) == (size_t) size;
    }
    fclose(f);
    return ok;
}

static int
promise_cache_load_firmware(promise_cache_t *dev)
{
    const char *even = device_get_config_string("fw_even");
    const char *odd  = device_get_config_string("fw_odd");
    uint8_t    *half;
    int         ok;

    if ((odd == NULL) || (odd[0] == '\0'))
        return promise_cache_load(even, dev->fw, 32768);

    half = (uint8_t *) malloc(32768);
    ok   = promise_cache_load(even, half, 16384) && promise_cache_load(odd, half + 16384, 16384);
    for (int i = 0; ok && (i < 16384); i++) {
        dev->fw[i * 2]     = half[i];
        dev->fw[i * 2 + 1] = half[16384 + i];
    }
    free(half);
    return ok;
}

static void
promise_cache_add_drive(promise_cache_t *dev, pcard_cfg_t *cfg, int n, int id)
{
    const hard_disk_t   *h = &hdd[id];
    pcard_drive_cfg_t   *d = &cfg->drive[n];
    uint32_t             tracks;

    if (!hdd_image_load(id))
        return;
    dev->hdd_num[n] = (int8_t) id;
    d->sectors      = hdd_image_get_last_sector(id) + 1;
    d->heads        = (uint8_t) ((h->hpc > 16) ? 16 : h->hpc);
    d->spt          = (uint8_t) ((h->spt > 63) ? 63 : h->spt);
    if ((d->sectors > 16514064) || (d->heads == 0) || (d->spt == 0)) {
        d->heads = 16;
        d->spt   = 63;
    }
    tracks  = d->sectors / ((uint32_t) d->heads * d->spt);
    d->cyls = (uint16_t) ((tracks > 16383) ? 16383 : tracks);
    if (h->model != NULL)
        snprintf(d->model, sizeof(d->model), "%s%s%s", h->vendor ? h->vendor : "", h->vendor ? " " : "", h->model);
    else
        snprintf(d->model, sizeof(d->model), "86B_HD%02i", id);
    snprintf(d->serial, sizeof(d->serial), "%08i", id);
    snprintf(d->fw, sizeof(d->fw), "1.0");
    d->no_lba = !device_get_config_int("drive_lba");
    promise_cache_msg(dev, "drive %i: %s, CHS %i/%i/%i, %u sectors", n, d->model, d->cyls, d->heads, d->spt, d->sectors);
}

static void
promise_cache_reset(void *priv)
{
    promise_cache_t *dev = (promise_cache_t *) priv;

    /* RAM is cleared by the firmware; the cache is lost, as with the real button. */
    if (dev->card != NULL)
        pcard_reset(dev->card);
}

static void
promise_cache_close(void *priv)
{
    promise_cache_t *dev = (promise_cache_t *) priv;

    if (dev->card != NULL)
        pcard_free(dev->card);
    for (int i = 0; i < PCARD_DRIVES; i++)
        if (dev->hdd_num[i] >= 0)
            hdd_image_close((uint8_t) dev->hdd_num[i]);
    free(dev->bios.rom);
    if (dev->log != NULL)
        fclose(dev->log);
    free(dev);
}

static void *
promise_cache_init(UNUSED(const device_t *info))
{
    promise_cache_t *dev = (promise_cache_t *) calloc(1, sizeof(promise_cache_t));
    pcard_cfg_t      cfg;
    FILE            *f;
    int              ram;

    memset(dev->hdd_num, -1, sizeof(dev->hdd_num));
    dev->log_level = device_get_config_int("log");
    if (dev->log_level) {
        char path[1024];

        path_append_filename(path, usr_path, "promise_cache.log");
        dev->log = plat_fopen(path, "wb");
    }

    if (!promise_cache_load_firmware(dev)) {
        promise_cache_msg(dev, "no firmware image, or not 32 KB (or two of 16 KB): the card stays off");
        return dev;
    }
    promise_cache_msg(dev, "firmware type %02X version %u.%u", dev->fw[0x40], dev->fw[0x41], dev->fw[0x42]);

    dev->bios.rom  = (uint8_t *) malloc(BIOS_SIZE);
    dev->bios.sz   = BIOS_SIZE;
    dev->bios.mask = BIOS_SIZE - 1;
    dev->bios_ok   = promise_cache_load(device_get_config_string("bios_fn"), dev->bios.rom, BIOS_SIZE);
    if (dev->bios_ok)
        mem_mapping_add(&dev->bios.mapping, 0xdc000, BIOS_SIZE, rom_read, rom_readw, rom_readl, promise_cache_rom_write,
                        promise_cache_rom_writew, promise_cache_rom_writel,
                        dev->bios.rom, MEM_MAPPING_EXTERNAL, &dev->bios);
    else
        promise_cache_msg(dev, "no option ROM, or smaller than 16 KB");

    memset(&cfg, 0, sizeof(cfg));
    cfg.fw         = dev->fw;
    ram            = device_get_config_int("ram");
    cfg.simm[0]    = (uint32_t) ((ram == 4096) ? 2048 : (ram == 16384) ? 8192 : ram) * 1024;
    cfg.simm[1]    = ((ram == 4096) || (ram == 16384)) ? cfg.simm[0] : 0;
    cfg.strap      = (uint8_t) device_get_config_int("strap");
    cfg.ctx        = dev;
    cfg.read       = promise_cache_disk_read;
    cfg.write      = promise_cache_disk_write;
    cfg.host_irq   = promise_cache_irq;
    cfg.rom_seg    = promise_cache_rom_seg;
    cfg.log        = promise_cache_card_log;
    cfg.log_level  = dev->log_level;
    cfg.eeprom_changed = promise_cache_eeprom;

    memset(cfg.eeprom, 0xff, sizeof(cfg.eeprom));
    f = nvr_fopen(EEPROM_FILE, "rb");
    if (f != NULL) {
        uint8_t b[128];

        if (fread(b, 1, sizeof(b), f) == sizeof(b))
            for (int i = 0; i < 64; i++)
                cfg.eeprom[i] = (uint16_t) (b[i * 2] | (b[i * 2 + 1] << 8));
        fclose(f);
    }

    for (int i = 0; i < HDD_NUM; i++)
        if ((hdd[i].bus_type == HDD_BUS_IDE) && (hdd[i].ide_channel < PCARD_DRIVES) && (dev->hdd_num[hdd[i].ide_channel] < 0))
            promise_cache_add_drive(dev, &cfg, hdd[i].ide_channel, i);

    dev->card = pcard_new(&cfg);

    dev->base = (cfg.strap & 0x40) ? HDC_PRIMARY_BASE : HDC_SECONDARY_BASE;
    io_sethandler(dev->base, 8, promise_cache_inb, promise_cache_inw, promise_cache_inl, promise_cache_outb,
                  promise_cache_outw, promise_cache_outl, dev);
    io_sethandler(dev->base + 0x206, 1, promise_cache_inb, NULL, NULL, promise_cache_outb, NULL, NULL, dev);

    dev->last_tsc = (uint64_t) tsc;
    timer_add(&dev->timer, promise_cache_timer, dev, 0);
    timer_set_delay_u64(&dev->timer, (uint64_t) (SLICE_US * (double) TIMER_USEC));

    return dev;
}

#define ROM_FILE_FILTER "ROM files (*.bin *.rom)|*.bin,*.rom"

// clang-format off
static const device_config_t promise_cache_config[] = {
    {
        .name           = "fw_even",
        .description    = "Card firmware (32 KB image, or the even chip)",
        .type           = CONFIG_FNAME,
        .default_string = NULL,
        .default_int    = 0,
        .file_filter    = ROM_FILE_FILTER,
        .spinner        = { 0 },
        .selection      = { },
        .bios           = { { 0 } }
    },
    {
        .name           = "fw_odd",
        .description    = "Card firmware, odd chip (only for a pair)",
        .type           = CONFIG_FNAME,
        .default_string = NULL,
        .default_int    = 0,
        .file_filter    = ROM_FILE_FILTER,
        .spinner        = { 0 },
        .selection      = { },
        .bios           = { { 0 } }
    },
    {
        .name           = "bios_fn",
        .description    = "PC BIOS (option ROM, 16 KB)",
        .type           = CONFIG_FNAME,
        .default_string = NULL,
        .default_int    = 0,
        .file_filter    = ROM_FILE_FILTER,
        .spinner        = { 0 },
        .selection      = { },
        .bios           = { { 0 } }
    },
    {
        .name           = "ram",
        .description    = "Cache memory",
        .type           = CONFIG_SELECTION,
        .default_string = NULL,
        .default_int    = 2048,
        .file_filter    = NULL,
        .spinner        = { 0 },
        .selection      = {
            { .description = "512 KB", .value =   512 },
            { .description = "2 MB",   .value =  2048 },
            { .description = "4 MB",   .value =  4096 },
            { .description = "8 MB",   .value =  8192 },
            { .description = "16 MB",  .value = 16384 },
            { .description = ""                       }
        },
        .bios           = { { 0 } }
    },
    {
        .name           = "strap",
        .description    = "Address",
        .type           = CONFIG_SELECTION,
        .default_string = NULL,
        .default_int    = 0x40,
        .file_filter    = NULL,
        .spinner        = { 0 },
        .selection      = {
            { .description = "Primary (1F0h, IRQ 14)",   .value = 0x40 },
            { .description = "Secondary (170h, IRQ 15)", .value = 0x00 },
            { .description = ""                                        }
        },
        .bios           = { { 0 } }
    },
    {
        .name           = "drive_lba",
        .description    = "Drives support LBA",
        .type           = CONFIG_BINARY,
        .default_string = NULL,
        .default_int    = 1,
        .file_filter    = NULL,
        .spinner        = { 0 },
        .selection      = { { 0 } },
        .bios           = { { 0 } }
    },
    {
        .name           = "log",
        .description    = "Log to promise_cache.log",
        .type           = CONFIG_SELECTION,
        .default_string = NULL,
        .default_int    = 0,
        .file_filter    = NULL,
        .spinner        = { 0 },
        .selection      = {
            { .description = "Off",                      .value = 0 },
            { .description = "Commands",                 .value = 1 },
            { .description = "Commands and card ports",  .value = 2 },
            { .description = ""                                     }
        },
        .bios           = { { 0 } }
    },
    { .name = "", .description = "", .type = CONFIG_END }
};
// clang-format on

const device_t promise_cache_vlb_device = {
    .name          = "Promise DC4030VL / EIDE4030Plus Caching IDE",
    .internal_name = "promise_cache_vlb",
    .flags         = DEVICE_VLB,
    .local         = 0,
    .init          = promise_cache_init,
    .close         = promise_cache_close,
    .reset         = promise_cache_reset,
    .available     = NULL,
    .speed_changed = NULL,
    .force_redraw  = NULL,
    .config        = promise_cache_config,
    .short_name    = "Promise DC4030VL",
    .ide_boards    = ide_boards_pri_sec
};
