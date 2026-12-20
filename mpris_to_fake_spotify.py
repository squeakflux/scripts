#!/usr/bin/env python3

# INFO: script for simulate spotify rpc using vlc,mpv or elisa players  ,  need installed  playerctl python-gobject gtk3
import asyncio
import shutil
import subprocess
import threading

from dbus_next import Variant
from dbus_next.aio.message_bus import MessageBus
from dbus_next.constants import PropertyAccess
from dbus_next.service import ServiceInterface, method, dbus_property

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, GLib

BUS_NAME = "org.mpris.MediaPlayer2.spotify"
OBJECT_PATH = "/org/mpris/MediaPlayer2"
POLL_INTERVAL = 1
SUPPORTED_PLAYERS = ("mpv", "vlc", "elisa")
UNKNOWN = "Desconhecido"


def playerctl(player, *args):
    try:
        result = subprocess.run(
            ["playerctl", "-p", player, *args],
            capture_output=True,
            text=True,
            timeout=2,
        )
        return result.stdout.strip() if result.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def find_playing_player():
    try:
        result = subprocess.run(
            ["playerctl", "-l"],
            capture_output=True,
            text=True,
            timeout=2,
        )
        if result.returncode:
            return None

        players = [
            name
            for name in result.stdout.splitlines()
            if any(app in name.lower() for app in SUPPORTED_PLAYERS)
        ]

        for name in players:
            if (playerctl(name, "status") or "").lower() == "playing":
                return name
    except (OSError, subprocess.TimeoutExpired):
        pass

    return None


def get_metadata(player):
    def value(key):
        return playerctl(player, "metadata", "--format", "{{" + key + "}}") or ""

    try:
        length = int(float(value("mpris:length") or 0))
    except (ValueError, TypeError):
        length = 0

    metadata = {
        "mpris:trackid": Variant("o", "/org/mpris/MediaPlayer2/track/0"),
        "mpris:length": Variant("x", length),
        "xesam:title": Variant("s", value("title") or UNKNOWN),
        "xesam:artist": Variant("as", [value("artist") or UNKNOWN]),
        "xesam:album": Variant("s", value("album") or UNKNOWN),
    }

    art_url = value("mpris:artUrl")
    if art_url:
        metadata["mpris:artUrl"] = Variant("s", art_url)

    url = value("xesam:url")
    if url:
        metadata["xesam:url"] = Variant("s", url)

    return metadata


class SpotifyRoot(ServiceInterface):
    def __init__(self):
        super().__init__("org.mpris.MediaPlayer2")

    @dbus_property(access=PropertyAccess.READ)
    def CanQuit(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def CanRaise(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def HasTrackList(self) -> "b":
        return False

    @dbus_property(access=PropertyAccess.READ)
    def Identity(self) -> "s":
        return "Spotify"

    @dbus_property(access=PropertyAccess.READ)
    def DesktopEntry(self) -> "s":
        return "spotify"

    @dbus_property(access=PropertyAccess.READ)
    def SupportedUriSchemes(self) -> "as":
        return ["file", "http", "https"]

    @dbus_property(access=PropertyAccess.READ)
    def SupportedMimeTypes(self) -> "as":
        return ["audio/mpeg", "audio/ogg", "audio/flac", "audio/mp4"]

    @method()
    def Raise(self):
        pass

    @method()
    def Quit(self):
        pass


class SpotifyPlayer(ServiceInterface):
    def __init__(self):
        super().__init__("org.mpris.MediaPlayer2.Player")
        self.player = None
        self.metadata = {
            "mpris:trackid": Variant("o", "/org/mpris/MediaPlayer2/track/0"),
            "mpris:length": Variant("x", 0),
            "xesam:title": Variant("s", UNKNOWN),
            "xesam:artist": Variant("as", [UNKNOWN]),
            "xesam:album": Variant("s", UNKNOWN),
        }
        self.position = 0

    def command(self, *args):
        if self.player:
            playerctl(self.player, *args)

    def set_player(self, player):
        self.player = player
        self.metadata = get_metadata(player)
        try:
            self.position = int(float(playerctl(player, "position") or 0) * 1_000_000)
        except (ValueError, TypeError):
            self.position = 0
        self.emit_properties_changed(
            {
                "PlaybackStatus": "Playing",
                "Metadata": self.metadata,
                "Position": self.position,
            }
        )

    @dbus_property(access=PropertyAccess.READ)
    def PlaybackStatus(self) -> "s":
        return "Playing" if self.player else "Stopped"

    @dbus_property(access=PropertyAccess.READ)
    def LoopStatus(self) -> "s":
        return "None"

    @dbus_property(access=PropertyAccess.READWRITE)
    def Rate(self) -> "d":
        return 1.0

    @Rate.setter
    def Rate(self, value):
        pass

    @dbus_property(access=PropertyAccess.READWRITE)
    def Shuffle(self) -> "b":
        return False

    @Shuffle.setter
    def Shuffle(self, value):
        pass

    @dbus_property(access=PropertyAccess.READ)
    def Metadata(self) -> "a{sv}":
        return self.metadata

    @dbus_property(access=PropertyAccess.READWRITE)
    def Volume(self) -> "d":
        return 1.0

    @Volume.setter
    def Volume(self, value):
        pass

    @dbus_property(access=PropertyAccess.READ)
    def Position(self) -> "x":
        return self.position

    @dbus_property(access=PropertyAccess.READ)
    def MinimumRate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def MaximumRate(self) -> "d":
        return 1.0

    @dbus_property(access=PropertyAccess.READ)
    def CanGoNext(self) -> "b":
        return self.player is not None

    @dbus_property(access=PropertyAccess.READ)
    def CanGoPrevious(self) -> "b":
        return self.player is not None

    @dbus_property(access=PropertyAccess.READ)
    def CanPlay(self) -> "b":
        return self.player is not None

    @dbus_property(access=PropertyAccess.READ)
    def CanPause(self) -> "b":
        return self.player is not None

    @dbus_property(access=PropertyAccess.READ)
    def CanSeek(self) -> "b":
        return self.player is not None

    @dbus_property(access=PropertyAccess.READ)
    def CanControl(self) -> "b":
        return self.player is not None

    @method()
    async def Play(self):
        self.command("play")

    @method()
    async def Pause(self):
        self.command("pause")

    @method()
    async def PlayPause(self):
        self.command("play-pause")

    @method()
    async def Stop(self):
        self.command("stop")

    @method()
    async def Next(self):
        self.command("next")

    @method()
    async def Previous(self):
        self.command("previous")

    @method()
    async def Seek(self, Offset: "x"):
        if self.player:
            target = max(0, self.position / 1_000_000 + Offset / 1_000_000)
            self.command("position", str(target))

    @method()
    async def SetPosition(self, TrackId: "o", Position: "x"):
        if self.player:
            self.command("position", str(max(0, Position / 1_000_000)))

    @method()
    async def OpenUri(self, Uri: "s"):
        self.command("open", Uri)


class TrayApp:
    def __init__(self):
        self.loop = asyncio.new_event_loop()
        self.stop_event = asyncio.Event()
        self.thread = threading.Thread(target=self.run_async, daemon=True)

        self.icon = Gtk.StatusIcon.new_from_icon_name("audio-x-generic")
        self.icon.set_tooltip_text("Spotify RPC: aguardando player")
        self.icon.set_visible(True)

        menu = Gtk.Menu()
        quit_item = Gtk.MenuItem(label="Fechar")
        quit_item.connect("activate", self.quit)
        menu.append(quit_item)
        menu.show_all()
        self.icon.connect("popup-menu", self.show_menu)
        self.menu = menu

        self.thread.start()

    def show_menu(self, icon, button, activate_time):
        self.menu.popup(
            None, None, Gtk.StatusIcon.position_menu, icon, button, activate_time
        )

    def update_tooltip(self, text):
        GLib.idle_add(self.icon.set_tooltip_text, text)

    def run_async(self):
        asyncio.set_event_loop(self.loop)
        self.loop.run_until_complete(self.service())
        self.loop.close()

    async def service(self):
        if not shutil.which("playerctl"):
            self.update_tooltip("Erro: playerctl não instalado")
            GLib.idle_add(self.quit)
            return

        bus = await MessageBus().connect()
        root = SpotifyRoot()
        player = SpotifyPlayer()
        bus.export(OBJECT_PATH, root)
        bus.export(OBJECT_PATH, player)

        owns_name = False
        active_player = None

        try:
            while not self.stop_event.is_set():
                selected = find_playing_player()

                if selected:
                    if not owns_name:
                        await bus.request_name(BUS_NAME)
                        owns_name = True

                    if selected != active_player:
                        player.set_player(selected)
                        active_player = selected
                    else:
                        player.metadata = get_metadata(selected)
                        try:
                            player.position = int(
                                float(playerctl(selected, "position") or 0) * 1_000_000
                            )
                        except (ValueError, TypeError):
                            player.position = 0
                        player.emit_properties_changed(
                            {
                                "Metadata": player.metadata,
                                "Position": player.position,
                            }
                        )

                    self.update_tooltip(f"Spotify RPC ativo: {selected}")
                else:
                    if owns_name:
                        await bus.release_name(BUS_NAME)
                        owns_name = False

                    active_player = None
                    player.player = None
                    self.update_tooltip("Spotify RPC: aguardando player")

                await asyncio.sleep(POLL_INTERVAL)
        finally:
            if owns_name:
                await bus.release_name(BUS_NAME)
            bus.disconnect()

    def quit(self, *_args):
        if not self.loop.is_closed():
            self.loop.call_soon_threadsafe(self.stop_event.set)
        self.icon.set_visible(False)
        Gtk.main_quit()


if __name__ == "__main__":
    import os
    import sys
    import subprocess

    if os.environ.get("SPOTIFY_RPC_BACKGROUND") != "1":
        env = os.environ.copy()
        env["SPOTIFY_RPC_BACKGROUND"] = "1"

        subprocess.Popen(
            [sys.executable, os.path.abspath(__file__)],
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        sys.exit(0)

    app = TrayApp()
    Gtk.main()
