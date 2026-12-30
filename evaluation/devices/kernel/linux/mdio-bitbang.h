#pragma once
#include <stddef.h>
typedef unsigned short u16;
typedef unsigned char u8;
struct mdiobb_ctrl;
struct mdiobb_ops {
    void *owner;
    void (*set_mdc)(struct mdiobb_ctrl *, int);
    void (*set_mdio_dir)(struct mdiobb_ctrl *, int);
    void (*set_mdio_data)(struct mdiobb_ctrl *, int);
    int (*get_mdio_data)(struct mdiobb_ctrl *);
};
struct mdiobb_ctrl {
    const struct mdiobb_ops *ops;
    int override_op_c22, op_c22_read, op_c22_write;
};
struct mii_bus {
    void *priv;
    unsigned phy_ignore_ta_mask;
    int (*read)(struct mii_bus *, int, int);
    int (*write)(struct mii_bus *, int, int, u16);
    int (*read_c45)(struct mii_bus *, int, int, int);
    int (*write_c45)(struct mii_bus *, int, int, int, u16);
};
struct mii_bus *mdiobus_alloc(void);
void mdiobus_free(struct mii_bus *);
struct mii_bus *alloc_mdio_bitbang(struct mdiobb_ctrl *);
void free_mdio_bitbang(struct mii_bus *);
