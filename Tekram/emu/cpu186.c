/*
 * Small real-mode interpreter for the Promise caching cards: 80186
 * instructions, and an 80286's NMI (blocked until IRET). The firmware needs
 * the latter: its handler re-arms the gate array just before its IRET, and at
 * 5B7Dh runs an IRET only to let NMI in again.
 * Cycle counts are approximate (80186, 16-bit bus, zero wait states).
 */
#include <string.h>
#include "cpu186.h"

#define AX c->r[C186_AX]
#define CX c->r[C186_CX]
#define DX c->r[C186_DX]
#define BX c->r[C186_BX]
#define SP c->r[C186_SP]
#define BP c->r[C186_BP]
#define SI c->r[C186_SI]
#define DI c->r[C186_DI]
#define LIN(sg, of) (((((uint32_t) (sg)) << 4) + (uint16_t) (of)) & 0xfffff)
#define CYC(n)      (c->cycles -= (n))

typedef struct {
    uint8_t  modrm, reg, rm, mod;
    uint16_t off;
    int      sg; /* segment register number */
} ea_t;

static uint8_t
get8(cpu186_t *c, int n)
{
    return (n & 4) ? (uint8_t) (c->r[n & 3] >> 8) : (uint8_t) c->r[n];
}

static void
set8(cpu186_t *c, int n, uint8_t v)
{
    if (n & 4)
        c->r[n & 3] = (uint16_t) ((c->r[n & 3] & 0x00ff) | (v << 8));
    else
        c->r[n] = (uint16_t) ((c->r[n] & 0xff00) | v);
}

static uint8_t
fetch8(cpu186_t *c)
{
    return c->rb(c->ctx, LIN(c->s[C186_CS], c->ip++));
}

static uint16_t
fetch16(cpu186_t *c)
{
    uint16_t v = fetch8(c);
    return (uint16_t) (v | (fetch8(c) << 8));
}

/* A word at offset FFFFh wraps to offset 0 of the same segment. */
static uint16_t
rdw(cpu186_t *c, int sg, uint16_t off)
{
    if (off == 0xffff)
        return (uint16_t) (c->rb(c->ctx, LIN(c->s[sg], off)) | (c->rb(c->ctx, LIN(c->s[sg], 0)) << 8));
    return c->rw(c->ctx, LIN(c->s[sg], off));
}

static void
wrw(cpu186_t *c, int sg, uint16_t off, uint16_t v)
{
    if (off == 0xffff) {
        c->wb(c->ctx, LIN(c->s[sg], off), (uint8_t) v);
        c->wb(c->ctx, LIN(c->s[sg], 0), (uint8_t) (v >> 8));
    } else
        c->ww(c->ctx, LIN(c->s[sg], off), v);
}

static void
push(cpu186_t *c, uint16_t v)
{
    SP -= 2;
    wrw(c, C186_SS, SP, v);
}

static uint16_t
pop(cpu186_t *c)
{
    uint16_t v = rdw(c, C186_SS, SP);
    SP += 2;
    return v;
}

static uint8_t
parity(uint8_t v)
{
    v ^= v >> 4;
    v ^= v >> 2;
    v ^= v >> 1;
    return !(v & 1);
}

static void
szp(cpu186_t *c, uint16_t v, int w)
{
    c->pf = parity((uint8_t) v);
    if (w) {
        c->zf = (v == 0);
        c->sf = v >> 15;
    } else {
        c->zf = ((v & 0xff) == 0);
        c->sf = (v >> 7) & 1;
    }
}

uint16_t
cpu186_flags(const cpu186_t *c)
{
    return (uint16_t) (0x0002 | c->cf | (c->pf << 2) | (c->af << 4) | (c->zf << 6) | (c->sf << 7) | (c->tf << 8)
                       | (c->iff << 9) | (c->df << 10) | (c->of << 11));
}

static void
set_flags(cpu186_t *c, uint16_t f)
{
    c->cf  = f & 1;
    c->pf  = (f >> 2) & 1;
    c->af  = (f >> 4) & 1;
    c->zf  = (f >> 6) & 1;
    c->sf  = (f >> 7) & 1;
    c->tf  = (f >> 8) & 1;
    c->iff = (f >> 9) & 1;
    c->df  = (f >> 10) & 1;
    c->of  = (f >> 11) & 1;
}

static void
interrupt(cpu186_t *c, int vec)
{
    push(c, cpu186_flags(c));
    push(c, c->s[C186_CS]);
    push(c, c->ip);
    c->iff        = 0;
    c->tf         = 0;
    c->ip         = c->rw(c->ctx, (uint32_t) vec * 4);
    c->s[C186_CS] = c->rw(c->ctx, (uint32_t) vec * 4 + 2);
    CYC(42);
}

static void
div_error(cpu186_t *c)
{
    if (c->stop_div) {
        c->ip   = c->op_ip;
        c->stop = C186_DIVERR;
        return;
    }
    interrupt(c, 0);
}

static uint16_t
alu(cpu186_t *c, int op, uint16_t a, uint16_t b, int w)
{
    uint32_t mask = w ? 0xffff : 0xff;
    uint32_t sign = w ? 0x8000 : 0x80;
    uint32_t res;
    uint32_t ci = 0;

    a &= mask;
    b &= mask;
    switch (op) {
        case 2: /* ADC */
            ci = c->cf;
            /* fallthrough */
        case 0: /* ADD */
            res   = (uint32_t) a + b + ci;
            c->cf = res > mask;
            c->of = ((a ^ res) & (b ^ res) & sign) != 0;
            c->af = ((a ^ b ^ res) >> 4) & 1;
            break;
        case 3: /* SBB */
            ci = c->cf;
            /* fallthrough */
        case 5: /* SUB */
        case 7: /* CMP */
            res   = (uint32_t) a - b - ci;
            c->cf = (uint32_t) a < (uint32_t) b + ci;
            c->of = ((a ^ b) & (a ^ res) & sign) != 0;
            c->af = ((a ^ b ^ res) >> 4) & 1;
            break;
        case 1: /* OR */
            res   = a | b;
            c->cf = c->of = c->af = 0;
            break;
        case 4: /* AND */
            res   = a & b;
            c->cf = c->of = c->af = 0;
            break;
        default: /* XOR */
            res   = a ^ b;
            c->cf = c->of = c->af = 0;
            break;
    }
    res &= mask;
    szp(c, (uint16_t) res, w);
    return (uint16_t) res;
}

static uint16_t
shift(cpu186_t *c, int op, uint16_t v, int n, int w)
{
    uint32_t mask = w ? 0xffff : 0xff;
    uint32_t top  = w ? 0x8000 : 0x80;
    uint32_t x    = v & mask;
    uint32_t t;

    n &= 31; /* the 186 masks the count */
    if (n == 0)
        return (uint16_t) x;
    CYC(n);
    while (n--) {
        switch (op) {
            case 0: /* ROL */
                c->cf = (x & top) != 0;
                x     = ((x << 1) | c->cf) & mask;
                c->of = ((x & top) != 0) ^ c->cf;
                break;
            case 1: /* ROR */
                c->cf = x & 1;
                x     = (x >> 1) | (c->cf ? top : 0);
                c->of = ((x ^ (x << 1)) & top) != 0;
                break;
            case 2: /* RCL */
                t     = (x & top) != 0;
                x     = ((x << 1) | c->cf) & mask;
                c->cf = (uint8_t) t;
                c->of = ((x & top) != 0) ^ c->cf;
                break;
            case 3: /* RCR */
                t     = x & 1;
                x     = (x >> 1) | (c->cf ? top : 0);
                c->cf = (uint8_t) t;
                c->of = ((x ^ (x << 1)) & top) != 0;
                break;
            case 5: /* SHR */
                c->of = (x & top) != 0;
                c->cf = x & 1;
                x >>= 1;
                break;
            case 7: /* SAR */
                c->of = 0;
                c->cf = x & 1;
                x     = (x >> 1) | (x & top);
                break;
            default: /* SHL */
                c->cf = (x & top) != 0;
                x     = (x << 1) & mask;
                c->of = ((x & top) != 0) ^ c->cf;
                break;
        }
    }
    if (op >= 4)
        szp(c, (uint16_t) x, w);
    return (uint16_t) x;
}

static void
modrm(cpu186_t *c, ea_t *e, int seg_ovr)
{
    int sg = C186_DS;

    e->modrm = fetch8(c);
    e->mod   = e->modrm >> 6;
    e->reg   = (e->modrm >> 3) & 7;
    e->rm    = e->modrm & 7;
    if (e->mod == 3)
        return;

    switch (e->rm) {
        case 0:
            e->off = BX + SI;
            break;
        case 1:
            e->off = BX + DI;
            break;
        case 2:
            e->off = BP + SI;
            sg     = C186_SS;
            break;
        case 3:
            e->off = BP + DI;
            sg     = C186_SS;
            break;
        case 4:
            e->off = SI;
            break;
        case 5:
            e->off = DI;
            break;
        case 6:
            e->off = BP;
            sg     = C186_SS;
            break;
        default:
            e->off = BX;
            break;
    }
    if (e->mod == 0) {
        if (e->rm == 6) {
            e->off = fetch16(c);
            sg     = C186_DS;
        }
    } else if (e->mod == 1)
        e->off += (int8_t) fetch8(c);
    else
        e->off += fetch16(c);
    e->sg = (seg_ovr >= 0) ? seg_ovr : sg;
    CYC(6);
}

static uint16_t
rm_read(cpu186_t *c, ea_t *e, int w)
{
    if (e->mod == 3)
        return w ? c->r[e->rm] : get8(c, e->rm);
    return w ? rdw(c, e->sg, e->off) : c->rb(c->ctx, LIN(c->s[e->sg], e->off));
}

static void
rm_write(cpu186_t *c, ea_t *e, int w, uint16_t v)
{
    if (e->mod == 3) {
        if (w)
            c->r[e->rm] = v;
        else
            set8(c, e->rm, (uint8_t) v);
    } else if (w)
        wrw(c, e->sg, e->off, v);
    else
        c->wb(c->ctx, LIN(c->s[e->sg], e->off), (uint8_t) v);
}

static uint16_t
reg_read(cpu186_t *c, int n, int w)
{
    return w ? c->r[n] : get8(c, n);
}

static void
reg_write(cpu186_t *c, int n, int w, uint16_t v)
{
    if (w)
        c->r[n] = v;
    else
        set8(c, n, (uint8_t) v);
}

static int
cond(cpu186_t *c, int n)
{
    int r;

    switch (n >> 1) {
        case 0:
            r = c->of;
            break;
        case 1:
            r = c->cf;
            break;
        case 2:
            r = c->zf;
            break;
        case 3:
            r = c->cf | c->zf;
            break;
        case 4:
            r = c->sf;
            break;
        case 5:
            r = c->pf;
            break;
        case 6:
            r = c->sf != c->of;
            break;
        default:
            r = (c->sf != c->of) || c->zf;
            break;
    }
    return (n & 1) ? !r : r;
}

static uint16_t
str_src(cpu186_t *c, int sg, int w)
{
    return w ? rdw(c, sg, SI) : c->rb(c->ctx, LIN(c->s[sg], SI));
}

static uint16_t
str_dst(cpu186_t *c, int w)
{
    return w ? rdw(c, C186_ES, DI) : c->rb(c->ctx, LIN(c->s[C186_ES], DI));
}

static void
str_put(cpu186_t *c, int w, uint16_t v)
{
    if (w)
        wrw(c, C186_ES, DI, v);
    else
        c->wb(c->ctx, LIN(c->s[C186_ES], DI), (uint8_t) v);
}

/* One iteration of a string instruction. Returns 0 if a REPE/REPNE must end. */
static int
string_op(cpu186_t *c, uint8_t op, int ssg, int rep)
{
    int      w = op & 1;
    int      d = c->df ? -(1 + w) : (1 + w);
    uint16_t a, b;

    switch (op & 0xfe) {
        case 0x6c: /* INS */
            str_put(c, w, w ? c->inw(c->ctx, DX) : c->inb(c->ctx, DX));
            DI += d;
            CYC(8);
            break;
        case 0x6e: /* OUTS */
            a = str_src(c, ssg, w);
            if (w)
                c->outw(c->ctx, DX, a);
            else
                c->outb(c->ctx, DX, (uint8_t) a);
            SI += d;
            CYC(8);
            break;
        case 0xa4: /* MOVS */
            str_put(c, w, str_src(c, ssg, w));
            SI += d;
            DI += d;
            CYC(8);
            break;
        case 0xa6: /* CMPS */
            a = str_src(c, ssg, w);
            b = str_dst(c, w);
            SI += d;
            DI += d;
            alu(c, 7, a, b, w);
            CYC(22);
            return (rep == 1) ? c->zf : (rep == 2) ? !c->zf : 1;
        case 0xaa: /* STOS */
            str_put(c, w, AX);
            DI += d;
            CYC(9);
            break;
        case 0xac: /* LODS */
            reg_write(c, 0, w, str_src(c, ssg, w));
            SI += d;
            CYC(11);
            break;
        default: /* SCAS */
            b = str_dst(c, w);
            DI += d;
            alu(c, 7, AX, b, w);
            CYC(15);
            return (rep == 1) ? c->zf : (rep == 2) ? !c->zf : 1;
    }
    return 1;
}

/* F6h/F7h group: TEST, NOT, NEG, MUL, IMUL, DIV, IDIV. */
static void
group3(cpu186_t *c, ea_t *e, int w)
{
    uint16_t a = rm_read(c, e, w);
    uint32_t t;

    switch (e->reg) {
        case 0:
        case 1:
            alu(c, 4, a, w ? fetch16(c) : fetch8(c), w);
            break;
        case 2:
            rm_write(c, e, w, (uint16_t) ~a);
            break;
        case 3:
            rm_write(c, e, w, alu(c, 5, 0, a, w));
            break;
        case 4:
            if (w) {
                t     = (uint32_t) AX * a;
                AX    = (uint16_t) t;
                DX    = (uint16_t) (t >> 16);
                c->cf = c->of = DX != 0;
            } else {
                AX    = (uint16_t) ((AX & 0xff) * (a & 0xff));
                c->cf = c->of = (AX >> 8) != 0;
            }
            CYC(33);
            break;
        case 5:
            if (w) {
                int32_t p = (int32_t) (int16_t) AX * (int16_t) a;

                AX    = (uint16_t) p;
                DX    = (uint16_t) ((uint32_t) p >> 16);
                c->cf = c->of = p != (int16_t) p;
            } else {
                int16_t p = (int16_t) ((int8_t) AX * (int8_t) a);

                AX    = (uint16_t) p;
                c->cf = c->of = p != (int8_t) p;
            }
            CYC(35);
            break;
        case 6:
            CYC(35);
            if (w) {
                t = ((uint32_t) DX << 16) | AX;
                if (!a || (t / a) > 0xffff) {
                    div_error(c);
                    break;
                }
                AX = (uint16_t) (t / a);
                DX = (uint16_t) (t % a);
            } else {
                t = AX;
                a &= 0xff;
                if (!a || (t / a) > 0xff) {
                    div_error(c);
                    break;
                }
                AX = (uint16_t) (((t % a) << 8) | (t / a));
            }
            break;
        default:
            CYC(50);
            if (w) {
                int64_t n = (int32_t) (((uint32_t) DX << 16) | AX);
                int64_t d = (int16_t) a;

                if (!d || n / d > 32767 || n / d < -32767) {
                    div_error(c);
                    break;
                }
                AX = (uint16_t) (n / d);
                DX = (uint16_t) (n % d);
            } else {
                int n = (int16_t) AX;
                int d = (int8_t) a;

                if (!d || n / d > 127 || n / d < -127) {
                    div_error(c);
                    break;
                }
                AX = (uint16_t) (((n % d) << 8) | ((n / d) & 0xff));
            }
            break;
    }
}

/* FEh/FFh group. Returns 0 for an undefined encoding. */
static int
group5(cpu186_t *c, ea_t *e, int w)
{
    uint16_t a, b;
    uint8_t  cf;

    if (e->reg < 2) {
        cf    = c->cf;
        a     = alu(c, e->reg ? 5 : 0, rm_read(c, e, w), 1, w);
        c->cf = cf;
        rm_write(c, e, w, a);
        return 1;
    }
    if (!w || e->reg == 7)
        return 0;
    switch (e->reg) {
        case 2:
            a = rm_read(c, e, 1);
            push(c, c->ip);
            c->ip = a;
            CYC(12);
            break;
        case 4:
            c->ip = rm_read(c, e, 1);
            CYC(10);
            break;
        case 6:
            push(c, rm_read(c, e, 1));
            CYC(10);
            break;
        default: /* 3: CALL far, 5: JMP far */
            if (e->mod == 3)
                return 0;
            a = rdw(c, e->sg, e->off);
            b = rdw(c, e->sg, (uint16_t) (e->off + 2));
            if (e->reg == 3) {
                push(c, c->s[C186_CS]);
                push(c, c->ip);
            }
            c->ip         = a;
            c->s[C186_CS] = b;
            CYC(20);
            break;
    }
    return 1;
}

static void
decimal_adjust(cpu186_t *c, int sub)
{
    uint8_t al  = (uint8_t) AX;
    uint8_t old = al;
    uint8_t ocf = c->cf;

    if ((al & 15) > 9 || c->af) {
        al    = (uint8_t) (sub ? al - 6 : al + 6);
        c->af = 1;
    } else
        c->af = 0;
    if (old > 0x99 || ocf) {
        al    = (uint8_t) (sub ? al - 0x60 : al + 0x60);
        c->cf = 1;
    } else
        c->cf = 0;
    set8(c, 0, al);
    szp(c, al, 0);
}

static void
ascii_adjust(cpu186_t *c, int sub)
{
    if ((AX & 15) > 9 || c->af) {
        AX    = (uint16_t) (sub ? AX - 0x106 : AX + 0x106);
        c->af = c->cf = 1;
    } else
        c->af = c->cf = 0;
    AX &= 0xff0f;
}

static void
enter(cpu186_t *c)
{
    uint16_t size = fetch16(c);
    int      lvl  = fetch8(c) & 31;
    uint16_t frame;

    push(c, BP);
    frame = SP;
    if (lvl) {
        for (int i = 1; i < lvl; i++) {
            BP -= 2;
            push(c, rdw(c, C186_SS, BP));
        }
        push(c, frame);
    }
    BP = frame;
    SP -= size;
    CYC(15);
}

void
cpu186_reset(cpu186_t *c)
{
    memset(c->r, 0, sizeof(c->r));
    memset(c->s, 0, sizeof(c->s));
    c->s[C186_CS] = 0xffff;
    c->ip         = 0;
    set_flags(c, 0);
    c->irq_line       = 0;
    c->nmi_block = 0;
    c->stop      = C186_RUN;
}

void
cpu186_step(cpu186_t *c)
{
    ea_t     e;
    uint8_t  op;
    int      ovr = -1;
    int      rep = 0; /* 1 = REPE, 2 = REPNE */
    int      w;
    uint16_t a, b;

    if (c->stop) {
        c->cycles = 0;
        return;
    }
    if (c->intr) {
        if (c->irq_line && c->iff && !c->shadow)
            interrupt(c, c->intack(c->ctx));
        c->shadow = 0;
    } else if (c->irq_line && !c->nmi_block) {
        c->irq_line       = 0;
        c->nmi_block = 1;
        c->nmi_taken(c->ctx);
        interrupt(c, 2);
    }

    c->op_ip = c->ip;
    CYC(3);
again:
    op = fetch8(c);
    w  = op & 1;

    if (op < 0x40 && (op & 7) < 6) { /* ALU block */
        int f = op >> 3;

        if ((op & 7) < 4) {
            modrm(c, &e, ovr);
            if (op & 2) {
                a = alu(c, f, reg_read(c, e.reg, w), rm_read(c, &e, w), w);
                if (f != 7)
                    reg_write(c, e.reg, w, a);
            } else {
                a = alu(c, f, rm_read(c, &e, w), reg_read(c, e.reg, w), w);
                if (f != 7)
                    rm_write(c, &e, w, a);
            }
        } else {
            a = alu(c, f, AX, w ? fetch16(c) : fetch8(c), w);
            if (f != 7)
                reg_write(c, 0, w, a);
        }
        return;
    }

    switch (op) {
        case 0x06:
        case 0x0e:
        case 0x16:
        case 0x1e:
            push(c, c->s[op >> 3]);
            CYC(6);
            break;
        case 0x07:
        case 0x17:
        case 0x1f:
            c->s[op >> 3] = pop(c);
            CYC(5);
            break;

        case 0x0f: /* 386: conditional jumps with 16-bit distance */
            if (!c->is386)
                goto bad;
            op = fetch8(c);
            if ((op & 0xf0) != 0x80)
                goto bad;
            a = fetch16(c);
            if (cond(c, op & 15)) {
                c->ip += a;
                CYC(6);
            }
            break;
        case 0x66:
            if (!c->is386)
                goto bad;
            op = fetch8(c);
        next386:
            if (op == 0xf3) {
                rep = 1;
                op  = fetch8(c);
            }
            if (op == 0xfc || op == 0xfd) {
                c->df = op & 1;
                break;
            }
            if (op != 0x6d && op != 0x6f)
                goto bad;
            for (int n = rep ? CX : 1; n > 0; n--)
                for (int k = 0; k < 2; k++) {
                    c->wide = (uint8_t) (k + 1);
                    string_op(c, op, (ovr >= 0) ? ovr : C186_DS, 0);
                }
            c->wide = 0;
            if (rep)
                CX = 0;
            break;

        case 0x26:
        case 0x2e:
        case 0x36:
        case 0x3e:
            ovr = (op >> 3) & 3;
            goto again;
        case 0xf0: /* LOCK */
            goto again;
        case 0xf2:
            rep = 2;
            goto again;
        case 0xf3:
            rep = 1;
            if (c->is386 && c->rb(c->ctx, (((uint32_t) c->s[C186_CS] << 4) + c->ip) & 0xfffff) == 0x66) { /* F3 66 is the same as 66 F3 */
                fetch8(c);
                op = fetch8(c);
                goto next386;
            }
            goto again;

        case 0x27:
        case 0x2f:
            decimal_adjust(c, op == 0x2f);
            break;
        case 0x37:
        case 0x3f:
            ascii_adjust(c, op == 0x3f);
            break;

        case 0x40 ... 0x4f: { /* INC, DEC */
            uint8_t cf = c->cf;

            c->r[op & 7] = alu(c, (op & 8) ? 5 : 0, c->r[op & 7], 1, 1);
            c->cf        = cf;
            break;
        }
        case 0x50 ... 0x57:
            a = c->r[op & 7];
            if ((op & 7) == C186_SP)
                a = SP; /* the 286 pushes the old SP; a 186 pushed the new one */
            push(c, a);
            CYC(7);
            break;
        case 0x58 ... 0x5f:
            a            = pop(c);
            c->r[op & 7] = a;
            CYC(7);
            break;

        case 0x60: /* PUSHA */
            a = SP;
            push(c, AX);
            push(c, CX);
            push(c, DX);
            push(c, BX);
            push(c, a);
            push(c, BP);
            push(c, SI);
            push(c, DI);
            CYC(33);
            break;
        case 0x61: /* POPA */
            DI = pop(c);
            SI = pop(c);
            BP = pop(c);
            (void) pop(c);
            BX = pop(c);
            DX = pop(c);
            CX = pop(c);
            AX = pop(c);
            CYC(48);
            break;
        case 0x62: /* BOUND */
            modrm(c, &e, ovr);
            if (e.mod == 3)
                goto bad;
            a = rdw(c, e.sg, e.off);
            b = rdw(c, e.sg, (uint16_t) (e.off + 2));
            CYC(30);
            if ((int16_t) c->r[e.reg] < (int16_t) a || (int16_t) c->r[e.reg] > (int16_t) b)
                interrupt(c, 5);
            break;
        case 0x68:
            push(c, fetch16(c));
            CYC(7);
            break;
        case 0x6a:
            push(c, (uint16_t) (int8_t) fetch8(c));
            CYC(7);
            break;
        case 0x69:
        case 0x6b: { /* IMUL r,rm,imm */
            int32_t p;

            modrm(c, &e, ovr);
            a           = rm_read(c, &e, 1);
            b           = (op == 0x69) ? fetch16(c) : (uint16_t) (int8_t) fetch8(c);
            p           = (int32_t) (int16_t) a * (int16_t) b;
            c->r[e.reg] = (uint16_t) p;
            c->cf = c->of = p != (int16_t) p;
            CYC(24);
            break;
        }

        case 0x6c ... 0x6f:
        case 0xa4 ... 0xa7:
        case 0xaa ... 0xaf: {
            int ssg = (ovr >= 0) ? ovr : C186_DS;

            if (!rep) {
                string_op(c, op, ssg, 0);
                break;
            }
            CYC(6);
            while (CX) {
                CX--;
                if (!string_op(c, op, ssg, rep))
                    break;
                /* Leave for an interrupt or the end of the slice; resume at the prefix. */
                if (CX && (c->cycles <= 0 || (c->irq_line && (c->intr ? c->iff : !c->nmi_block)) || c->stop)) {
                    c->ip = c->op_ip;
                    break;
                }
            }
            break;
        }

        case 0x70 ... 0x7f:
            a = (uint16_t) (int8_t) fetch8(c);
            if (cond(c, op & 15)) {
                c->ip += a;
                CYC(10);
            }
            break;

        case 0x80 ... 0x83:
            modrm(c, &e, ovr);
            a = rm_read(c, &e, w);
            b = (op == 0x81) ? fetch16(c) : (op == 0x83) ? (uint16_t) (int8_t) fetch8(c) : fetch8(c);
            a = alu(c, e.reg, a, b, w);
            if (e.reg != 7)
                rm_write(c, &e, w, a);
            break;
        case 0x84:
        case 0x85:
            modrm(c, &e, ovr);
            alu(c, 4, rm_read(c, &e, w), reg_read(c, e.reg, w), w);
            break;
        case 0x86:
        case 0x87:
            modrm(c, &e, ovr);
            a = rm_read(c, &e, w);
            b = reg_read(c, e.reg, w);
            rm_write(c, &e, w, b);
            reg_write(c, e.reg, w, a);
            break;
        case 0x88:
        case 0x89:
            modrm(c, &e, ovr);
            rm_write(c, &e, w, reg_read(c, e.reg, w));
            break;
        case 0x8a:
        case 0x8b:
            modrm(c, &e, ovr);
            reg_write(c, e.reg, w, rm_read(c, &e, w));
            break;
        case 0x8c:
            modrm(c, &e, ovr);
            rm_write(c, &e, 1, c->s[e.reg & 3]);
            break;
        case 0x8d:
            modrm(c, &e, ovr);
            if (e.mod == 3)
                goto bad;
            c->r[e.reg] = e.off;
            break;
        case 0x8e:
            modrm(c, &e, ovr);
            c->s[e.reg & 3] = rm_read(c, &e, 1);
            break;
        case 0x8f:
            modrm(c, &e, ovr);
            rm_write(c, &e, 1, pop(c));
            break;

        case 0x90 ... 0x97:
            a            = AX;
            AX           = c->r[op & 7];
            c->r[op & 7] = a;
            break;
        case 0x98:
            AX = (uint16_t) (int8_t) AX;
            break;
        case 0x99:
            DX = (AX & 0x8000) ? 0xffff : 0;
            break;
        case 0x9a:
            a = fetch16(c);
            b = fetch16(c);
            push(c, c->s[C186_CS]);
            push(c, c->ip);
            c->ip         = a;
            c->s[C186_CS] = b;
            CYC(20);
            break;
        case 0x9b: /* WAIT */
            break;
        case 0x9c:
            push(c, cpu186_flags(c));
            CYC(6);
            break;
        case 0x9d:
            set_flags(c, pop(c));
            CYC(5);
            break;
        case 0x9e:
            set_flags(c, (uint16_t) ((cpu186_flags(c) & 0xff00) | (AX >> 8)));
            break;
        case 0x9f:
            set8(c, 4, (uint8_t) cpu186_flags(c));
            break;

        case 0xa0 ... 0xa3:
            e.mod = 0;
            e.off = fetch16(c);
            e.sg  = (ovr >= 0) ? ovr : C186_DS;
            CYC(6);
            if (op & 2)
                rm_write(c, &e, w, AX);
            else
                reg_write(c, 0, w, rm_read(c, &e, w));
            break;
        case 0xa8:
        case 0xa9:
            alu(c, 4, AX, w ? fetch16(c) : fetch8(c), w);
            break;

        case 0xb0 ... 0xb7:
            set8(c, op & 7, fetch8(c));
            break;
        case 0xb8 ... 0xbf:
            c->r[op & 7] = fetch16(c);
            break;

        case 0xc0:
        case 0xc1:
            modrm(c, &e, ovr);
            a = rm_read(c, &e, w);
            b = fetch8(c);
            rm_write(c, &e, w, shift(c, e.reg, a, b, w));
            CYC(3);
            break;
        case 0xd0 ... 0xd3:
            modrm(c, &e, ovr);
            a = rm_read(c, &e, w);
            rm_write(c, &e, w, shift(c, e.reg, a, (op & 2) ? (CX & 0xff) : 1, w));
            break;

        case 0xc2:
        case 0xc3:
            a     = (op == 0xc2) ? fetch16(c) : 0;
            c->ip = pop(c);
            SP += a;
            CYC(13);
            break;
        case 0xca:
        case 0xcb:
            a             = (op == 0xca) ? fetch16(c) : 0;
            c->ip         = pop(c);
            c->s[C186_CS] = pop(c);
            SP += a;
            CYC(19);
            break;
        case 0xc4:
        case 0xc5:
            modrm(c, &e, ovr);
            if (e.mod == 3)
                goto bad;
            a           = rdw(c, e.sg, e.off);
            b           = rdw(c, e.sg, (uint16_t) (e.off + 2));
            c->r[e.reg] = a;
            c->s[(op == 0xc4) ? C186_ES : C186_DS] = b;
            CYC(12);
            break;
        case 0xc6:
        case 0xc7:
            modrm(c, &e, ovr);
            rm_write(c, &e, w, w ? fetch16(c) : fetch8(c));
            break;
        case 0xc8:
            enter(c);
            break;
        case 0xc9:
            SP = BP;
            BP = pop(c);
            CYC(5);
            break;
        case 0xcc:
            interrupt(c, 3);
            break;
        case 0xcd:
            interrupt(c, fetch8(c));
            break;
        case 0xce:
            if (c->of)
                interrupt(c, 4);
            break;
        case 0xcf:
            c->nmi_block  = 0;
            c->ip         = pop(c);
            c->s[C186_CS] = pop(c);
            set_flags(c, pop(c));
            CYC(25);
            break;

        case 0xd4: /* AAM */
            b = fetch8(c);
            if (!b) {
                div_error(c);
                break;
            }
            a  = AX & 0xff;
            AX = (uint16_t) (((a / b) << 8) | (a % b));
            szp(c, AX, 0);
            CYC(16);
            break;
        case 0xd5: /* AAD */
            b  = fetch8(c);
            AX = (uint16_t) (((AX & 0xff) + (AX >> 8) * b) & 0xff);
            szp(c, AX, 0);
            CYC(12);
            break;
        case 0xd7: /* XLAT */
            set8(c, 0, c->rb(c->ctx, LIN(c->s[(ovr >= 0) ? ovr : C186_DS], (uint16_t) (BX + (AX & 0xff)))));
            CYC(8);
            break;
        case 0xd8 ... 0xdf: /* ESC: no coprocessor */
            modrm(c, &e, ovr);
            break;

        case 0xe0 ... 0xe3: { /* LOOPNE, LOOPE, LOOP, JCXZ */
            int take;

            a = (uint16_t) (int8_t) fetch8(c);
            if (op == 0xe3)
                take = (CX == 0);
            else {
                CX--;
                take = (CX != 0) && ((op == 0xe2) || ((op == 0xe1) ? c->zf : !c->zf));
            }
            CYC(3);
            if (take) {
                c->ip += a;
                CYC(9);
            }
            break;
        }
        case 0xe4:
        case 0xe5:
        case 0xec:
        case 0xed:
            a = (op & 8) ? DX : fetch8(c);
            CYC(7);
            reg_write(c, 0, w, w ? c->inw(c->ctx, a) : c->inb(c->ctx, a));
            break;
        case 0xe6:
        case 0xe7:
        case 0xee:
        case 0xef:
            a = (op & 8) ? DX : fetch8(c);
            CYC(6);
            if (w)
                c->outw(c->ctx, a, AX);
            else
                c->outb(c->ctx, a, (uint8_t) AX);
            break;

        case 0xe8:
            a = fetch16(c);
            push(c, c->ip);
            c->ip += a;
            CYC(12);
            break;
        case 0xe9:
            a = fetch16(c);
            c->ip += a;
            CYC(11);
            break;
        case 0xea:
            a             = fetch16(c);
            b             = fetch16(c);
            c->ip         = a;
            c->s[C186_CS] = b;
            CYC(11);
            break;
        case 0xeb:
            a = (uint16_t) (int8_t) fetch8(c);
            c->ip += a;
            CYC(11);
            break;

        case 0xf4:
            c->stop = C186_HALT;
            break;
        case 0xf5:
            c->cf ^= 1;
            break;
        case 0xf6:
        case 0xf7:
            modrm(c, &e, ovr);
            group3(c, &e, w);
            break;
        case 0xf8:
        case 0xf9:
            c->cf = op & 1;
            break;
        case 0xfa:
        case 0xfb:
            if (op & 1 && !c->iff)
                c->shadow = 1;
            c->iff = op & 1;
            break;
        case 0xfc:
        case 0xfd:
            c->df = op & 1;
            break;
        case 0xfe:
        case 0xff:
            modrm(c, &e, ovr);
            if (!group5(c, &e, w))
                goto bad;
            break;

        default:
bad:
            c->ip   = c->op_ip;
            if (c->ud) {
                interrupt(c, 6);
                break;
            }
            c->stop = C186_BADOP;
            break;
    }
}
