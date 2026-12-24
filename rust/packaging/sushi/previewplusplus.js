// SPDX-License-Identifier: GPL-3.0-or-later
//
// GNOME's Files shows notes and books when the space bar is pressed. It does so with Sushi, which
// takes plugins in its own language. This one only shows what `ppp glance` writes.
//
// Swift: PreviewViewController.swift

import Adw from 'gi://Adw';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Gdk from 'gi://Gdk';
import Gio from 'gi://Gio';

const {Renderer} = await import('resource:///org/gnome/NautilusPreviewer/js/core/pluginApi.js');

/** Sushi works without WebKit, and then without this preview. */
const WebKit = await import('gi://WebKit?version=6.0').then(module => module.default, () => null);

Gio._promisify(Gio.Subprocess.prototype, 'communicate_utf8_async', 'communicate_utf8_finish');

export const Klass = WebKit ? class PreviewPlusPlusRenderer extends Adw.Bin {
    static {
        GObject.registerClass({Implements: [Renderer]}, this);
    }

    constructor(file, _fileInfo, properties = {}) {
        super(properties);
        this._file = file;
        this._view = new WebKit.WebView({network_session: WebKit.NetworkSession.new_ephemeral()});
        // Nothing white flashes in a dark window.
        const transparent = new Gdk.RGBA();
        transparent.parse('transparent');
        this._view.set_background_color(transparent);
        this._view.connect('decide-policy', (_view, decision, kind) => this._decide(decision, kind));
        this._view.connect('context-menu', () => true);
        this.set_child(this._view);

        const style = Adw.StyleManager.get_default();
        style.connect_object('notify::dark', () => this._show(), this, GObject.ConnectFlags.DEFAULT);
        this._show();
    }

    async _show() {
        try {
            const path = this._file.get_path();
            if (path === null)
                throw new Error('Only files on this computer have a preview.');
            this._view.load_html(await this._page(path), null);
            this.markReady();
        } catch (error) {
            this.markFailed(error);
        }
    }

    async _page(path) {
        const look = Adw.StyleManager.get_default().dark ? ['--dark'] : [];
        const flags = Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE;
        const process = Gio.Subprocess.new(['ppp', 'glance', ...look, '--', path], flags);
        const [page, problem] = await process.communicate_utf8_async(null, this.cancellable);
        if (!process.get_successful())
            throw new GLib.Error(Gio.IOErrorEnum, Gio.IOErrorEnum.FAILED, problem.replace(/^Error: /, '').trim());
        return page;
    }

    /** Jumps within the page work. Everything else stays where it is. */
    _decide(decision, kind) {
        if (kind === WebKit.PolicyDecisionType.RESPONSE)
            return false;
        const action = decision.get_navigation_action();
        const [address] = action.get_request().get_uri().split('#');
        if (action.get_navigation_type() !== WebKit.NavigationType.LINK_CLICKED && /^(about|data):/.test(address))
            return false;
        if (action.get_request().get_uri().startsWith('about:blank#') || address.startsWith('data:'))
            return false;
        decision.ignore();
        return true;
    }

    get topBarStyle() {
        return Adw.ToolbarStyle.RAISED_BORDER;
    }
} : undefined;

export const contentTypes = WebKit ? ['text/markdown', 'application/epub+zip'] : [];
