"""Tray items for the tests of kwm.

Usage: test-tray.py <command fifo> <events file> <id>:<icon name>:<status>[:menu]...

Waits for the StatusNotifierWatcher of kwm, then registers one item for each
argument, in that order. An item with the fourth field "menu" has a dbusmenu
(com.canonical.dbusmenu) at /Menu with the layout of `LAYOUT` below; the
events that kwm sends to it ("clicked", "closed") go to the events file, one
line "menu EVENT ID" each. Then the script reads one command per line from
the fifo:

    status ID STATUS   give the item ID the status STATUS (Active, Passive
                       or NeedsAttention), with the NewStatus signal
    remove ID          close the connection of the item ID: the watcher
                       forgets it
    add ID:ICON:STATUS[:menu]
                       register one more item
"""

import asyncio
import sys

from dbus_next import Message, PropertyAccess, Variant
from dbus_next.aio import MessageBus
from dbus_next.service import ServiceInterface, dbus_property, method, signal

WATCHER = "org.kde.StatusNotifierWatcher"
MENU_PATH = "/Menu"

# The layout of the dbusmenu of an item with a menu: (id, properties,
# children). Refer to src/lib/tray/menu_rows.zig for the rows that kwm makes
# of it: Open, a separator, Checked, the heading More with Deep below it,
# Off (disabled); the hidden entry has no row.
LAYOUT = (
    0,
    {"children-display": "submenu"},
    [
        (1, {"label": "_Open", "icon-name": "colorapp"}, []),
        (2, {"type": "separator"}, []),
        (3, {"label": "Checked", "toggle-type": "checkmark", "toggle-state": 1}, []),
        (4, {"label": "More", "children-display": "submenu"}, [
            (5, {"label": "Deep", "toggle-type": "radio", "toggle-state": 0}, []),
        ]),
        (6, {"label": "Off", "enabled": False}, []),
        (7, {"label": "Hidden", "visible": False}, []),
    ],
)


def variant(value):
    if isinstance(value, bool):
        return Variant("b", value)
    if isinstance(value, int):
        return Variant("i", value)
    return Variant("s", value)


def layout(node):
    id_, props, children = node
    return [
        id_,
        {key: variant(value) for key, value in props.items()},
        [Variant("(ia{sv}av)", layout(child)) for child in children],
    ]


class Menu(ServiceInterface):
    def __init__(self, events):
        super().__init__("com.canonical.dbusmenu")
        self.events = events

    @dbus_property(access=PropertyAccess.READ)
    def Version(self) -> "u":
        return 3

    @dbus_property(access=PropertyAccess.READ)
    def Status(self) -> "s":
        return "normal"

    @dbus_property(access=PropertyAccess.READ)
    def TextDirection(self) -> "s":
        return "ltr"

    @dbus_property(access=PropertyAccess.READ)
    def IconThemePath(self) -> "as":
        return []

    @method()
    def GetLayout(self, parent_id: "i", depth: "i", props: "as") -> "u(ia{sv}av)":
        return [1, layout(LAYOUT)]

    @method()
    def GetGroupProperties(self, ids: "ai", props: "as") -> "a(ia{sv})":
        # The properties of the entries of the ids, as libdbusmenu asks for
        # them after GetLayout (kwm-menu, waybar).
        found = []

        def walk(node):
            id_, node_props, children = node
            if id_ in ids:
                found.append([id_, {key: variant(value) for key, value in node_props.items()
                                    if not props or key in props}])
            for child in children:
                walk(child)

        walk(LAYOUT)
        return found

    @method()
    def AboutToShow(self, id_: "i") -> "b":
        return False

    @method()
    def AboutToShowGroup(self, ids: "ai") -> "aiai":
        return [[], []]

    @method()
    def Event(self, id_: "i", event_id: "s", data: "v", timestamp: "u"):
        with open(self.events, "a") as f:
            f.write(f"menu {event_id} {id_}\n")

    # Version 3 of dbusmenu: libdbusmenu (kwm-menu) sends its events in
    # groups.
    @method()
    def EventGroup(self, events: "a(isvu)") -> "ai":
        with open(self.events, "a") as f:
            for id_, event_id, _, _ in events:
                f.write(f"menu {event_id} {id_}\n")
        return []


class Item(ServiceInterface):
    def __init__(self, id_, icon, status, menu):
        super().__init__("org.kde.StatusNotifierItem")
        self.id = id_
        self.icon = icon
        self.status = status
        self.menu = menu

    @dbus_property(access=PropertyAccess.READ)
    def Id(self) -> "s":
        return self.id

    @dbus_property(access=PropertyAccess.READ)
    def Status(self) -> "s":
        return self.status

    @dbus_property(access=PropertyAccess.READ)
    def IconName(self) -> "s":
        return self.icon

    @dbus_property(access=PropertyAccess.READ)
    def Menu(self) -> "o":
        return MENU_PATH if self.menu else "/"

    @signal()
    def NewStatus(self) -> "s":
        return self.status


async def call(bus, destination, path, interface, member, signature, body):
    return await bus.call(
        Message(
            destination=destination,
            path=path,
            interface=interface,
            member=member,
            signature=signature,
            body=body,
        )
    )


async def main():
    fifo, events, specs = sys.argv[1], sys.argv[2], sys.argv[3:]
    bus = await MessageBus().connect()
    while not (
        await call(
            bus,
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "NameHasOwner",
            "s",
            [WATCHER],
        )
    ).body[0]:
        await asyncio.sleep(0.1)

    # One connection for each item. The watcher keeps the order of the
    # registrations.
    items = {}

    async def add(spec):
        fields = spec.split(":")
        id_, icon, status = fields[:3]
        menu = len(fields) > 3 and fields[3] == "menu"
        item_bus = await MessageBus().connect()
        item = Item(id_, icon, status, menu)
        item_bus.export("/StatusNotifierItem", item)
        if menu:
            item_bus.export(MENU_PATH, Menu(events))
        await call(
            item_bus,
            WATCHER,
            "/StatusNotifierWatcher",
            WATCHER,
            "RegisterStatusNotifierItem",
            "s",
            [item_bus.unique_name],
        )
        items[id_] = (item_bus, item)

    for spec in specs:
        await add(spec)

    loop = asyncio.get_running_loop()
    with open(fifo) as commands:
        while True:
            line = await loop.run_in_executor(None, commands.readline)
            if not line:
                break
            words = line.split()
            if words[0] == "status":
                _, item = items[words[1]]
                item.status = words[2]
                item.NewStatus()
            elif words[0] == "remove":
                item_bus, _ = items.pop(words[1])
                item_bus.disconnect()
            elif words[0] == "add":
                await add(words[1])
    await asyncio.Event().wait()


asyncio.run(main())
