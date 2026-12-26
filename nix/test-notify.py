# A client of the notification server of kwm for test-notify.sh: it sends
# notifications and calls the control methods, and it writes each reply and
# each signal that it gets as one line.
#
# Usage: test-notify.py <command fifo> <result file>
#
# Commands, one per line:
#
#     notify TAG SUMMARY [KEY=VALUE ...]   Notify; writes "id TAG ID"
#         body=TEXT app=NAME icon=NAME replaces=ID timeout=MS urgency=0|1|2
#         actions=key,label,key,label stack=TAG value=N desktop=ENTRY
#         bgcolor=#.. fgcolor=#.. frcolor=#.. hlcolor=#.. image=WxH:RRGGBBAA
#         imagefile=PNG
#     close ID                               CloseNotification
#     call TAG METHOD [u:N]                  a method of the control
#                                            interface; writes "reply TAG
#                                            JSON" or "error TAG NAME"
#     get TAG PROPERTY                       writes "reply TAG JSON"
#     set-paused true|false
#     info                                   writes "info NAME VENDOR VERSION SPEC"
#     caps                                   writes "caps C1,C2,..."
#     inhibit-start ID WINDOW                InhibitStart of kwm (a lock of
#                                            the Inhibit portal)
#     inhibit-end ID                         InhibitEnd
#
# Signals: "closed ID REASON", "action ID KEY", "token ID TOKEN". Each line ends with a new
# line and the file is flushed, so the test can wait for it.
import asyncio
import json
import sys

from dbus_next import Message, MessageType, Variant
from PIL import Image
from dbus_next.aio import MessageBus

FDN = "org.freedesktop.Notifications"
FDN_PATH = "/org/freedesktop/Notifications"
CONTROL_NAME = "io.github.menduz.kwm"
CONTROL_PATH = "/io/github/menduz/kwm/Notifications"
CONTROL = "io.github.menduz.kwm.Notifications"

fifo, result_path = sys.argv[1], sys.argv[2]
result = open(result_path, "a", buffering=1)


def write(line):
    result.write(line + "\n")
    result.flush()


def plain(value):
    if isinstance(value, Variant):
        return plain(value.value)
    if isinstance(value, dict):
        return {k: plain(v) for k, v in value.items()}
    if isinstance(value, list):
        return [plain(v) for v in value]
    if isinstance(value, bytes):
        return value.hex()
    return value


async def call(bus, **kwargs):
    reply = await bus.call(Message(**kwargs))
    if reply.message_type == MessageType.ERROR:
        raise RuntimeError(reply.error_name)
    return reply.body


async def notify(bus, tag, summary, options):
    hints = {}
    actions = []
    if "urgency" in options:
        hints["urgency"] = Variant("y", int(options["urgency"]))
    if "stack" in options:
        hints["x-dunst-stack-tag"] = Variant("s", options["stack"])
    if "value" in options:
        hints["value"] = Variant("i", int(options["value"]))
    if "desktop" in options:
        hints["desktop-entry"] = Variant("s", options["desktop"])
    for color in ("bgcolor", "fgcolor", "frcolor", "hlcolor"):
        if color in options:
            hints[color] = Variant("s", options[color])
    if "imagefile" in options:
        # A PNG file as the raw image of the hint image-data.
        image = Image.open(options["imagefile"]).convert("RGBA")
        width, height = image.size
        hints["image-data"] = Variant("(iiibiiay)", [width, height, width * 4, True, 8, 4, image.tobytes()])
    if "image" in options:
        size, rgba = options["image"].split(":")
        width, height = (int(v) for v in size.split("x"))
        pixel = bytes.fromhex(rgba)
        hints["image-data"] = Variant("(iiibiiay)", [width, height, width * 4, True, 8, 4, pixel * (width * height)])
    if "actions" in options:
        actions = options["actions"].split(",")
    body = await call(
        bus,
        destination=FDN,
        path=FDN_PATH,
        interface=FDN,
        member="Notify",
        signature="susssasa{sv}i",
        body=[
            options.get("app", "test"),
            int(options.get("replaces", "0")),
            options.get("icon", ""),
            summary,
            options.get("body", ""),
            actions,
            hints,
            int(options.get("timeout", "-1")),
        ],
    )
    write(f"id {tag} {body[0]}")


async def handle(bus, line):
    words = line.split(" ")
    command = words[0]
    if command == "notify":
        options = {}
        for word in words[3:]:
            key, _, value = word.partition("=")
            options[key] = value.replace("\\s", " ")
        await notify(bus, words[1], words[2].replace("\\s", " "), options)
    elif command == "close":
        await call(bus, destination=FDN, path=FDN_PATH, interface=FDN, member="CloseNotification", signature="u", body=[int(words[1])])
    elif command == "info":
        body = await call(bus, destination=FDN, path=FDN_PATH, interface=FDN, member="GetServerInformation")
        write("info " + " ".join(body))
    elif command == "caps":
        body = await call(bus, destination=FDN, path=FDN_PATH, interface=FDN, member="GetCapabilities")
        write("caps " + ",".join(body[0]))
    elif command == "call":
        tag, method = words[1], words[2]
        signature = ""
        args = []
        for word in words[3:]:
            kind, _, value = word.partition(":")
            signature += kind
            args.append(int(value))
        try:
            body = await call(bus, destination=CONTROL_NAME, path=CONTROL_PATH, interface=CONTROL, member=method, signature=signature, body=args)
            write(f"reply {tag} {json.dumps(plain(body))}")
        except RuntimeError as error:
            write(f"error {tag} {error}")
    elif command == "get":
        body = await call(
            bus,
            destination=CONTROL_NAME,
            path=CONTROL_PATH,
            interface="org.freedesktop.DBus.Properties",
            member="Get",
            signature="ss",
            body=[CONTROL, words[2]],
        )
        write(f"reply {words[1]} {json.dumps(plain(body[0]))}")
    elif command in ("inhibit-start", "inhibit-end"):
        # A lock of the Inhibit portal, as kwm-portal sends it (AC6).
        member = "InhibitStart" if command == "inhibit-start" else "InhibitEnd"
        await call(
            bus,
            destination=CONTROL_NAME,
            path="/io/github/menduz/kwm",
            interface="io.github.menduz.kwm.Windows",
            member=member,
            signature="ss" if command == "inhibit-start" else "s",
            body=words[1:3] if command == "inhibit-start" else words[1:2],
        )
        write(f"{command} {words[1]}")
    elif command == "set-paused":
        await call(
            bus,
            destination=CONTROL_NAME,
            path=CONTROL_PATH,
            interface="org.freedesktop.DBus.Properties",
            member="Set",
            signature="ssv",
            body=[CONTROL, "Paused", Variant("b", words[1] == "true")],
        )
        write(f"paused {words[1]}")
    else:
        write(f"unknown {command}")


async def main():
    bus = await MessageBus().connect()

    def on_message(message):
        if message.message_type != MessageType.SIGNAL or message.interface != FDN:
            return
        if message.member == "NotificationClosed":
            write(f"closed {message.body[0]} {message.body[1]}")
        elif message.member == "ActionInvoked":
            write(f"action {message.body[0]} {message.body[1]}")
        elif message.member == "ActivationToken":
            write(f"token {message.body[0]} {message.body[1]}")

    bus.add_message_handler(on_message)
    await call(
        bus,
        destination="org.freedesktop.DBus",
        path="/org/freedesktop/DBus",
        interface="org.freedesktop.DBus",
        member="AddMatch",
        signature="s",
        body=[f"type='signal',interface='{FDN}'"],
    )
    write("ready")

    loop = asyncio.get_running_loop()
    with open(fifo) as commands:
        while True:
            line = await loop.run_in_executor(None, commands.readline)
            if not line:
                break
            line = line.rstrip("\n")
            if line:
                try:
                    await handle(bus, line)
                except Exception as error:  # noqa: BLE001
                    write(f"failed {line} {error!r}")
            write("done")


asyncio.run(main())
