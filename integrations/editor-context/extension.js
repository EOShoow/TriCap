'use strict';

const vscode = require('vscode');
const fs = require('node:fs');
const net = require('node:net');
const path = require('node:path');
const { randomBytes } = require('node:crypto');

function applicationIdentifier() {
    const name = vscode.env.appName.toLowerCase();
    if (name.includes('antigravity')) return 'com.google.antigravity';
    if (name.includes('insiders')) return 'com.microsoft.VSCodeInsiders';
    if (name.includes('visual studio code')) return 'com.microsoft.VSCode';
    return undefined;
}

function focusedEditor() {
    const editor = vscode.window.activeTextEditor;
    if (!vscode.window.state.focused || !editor || editor.document.uri.scheme !== 'file') return undefined;
    const folder = vscode.workspace.getWorkspaceFolder(editor.document.uri);
    return {
        path: editor.document.uri.fsPath,
        workspace: folder?.uri.scheme === 'file' ? folder.uri.fsPath : undefined,
        line: editor.selection.start.line + 1,
        endLine: editor.selection.end.line + 1
    };
}

function activate(context) {
    const application = applicationIdentifier();
    if (process.platform !== 'darwin' || !application) return;
    const uid = process.getuid();
    const directory = `/private/tmp/tricap-editor-${uid}`;
    try {
        fs.mkdirSync(directory, { mode: 0o700 });
    } catch (error) {
        if (error.code !== 'EEXIST') return;
    }
    const info = fs.lstatSync(directory);
    if (!info.isDirectory() || info.uid !== uid || (info.mode & 0o777) !== 0o700) return;

    for (const name of fs.readdirSync(directory)) {
        const entry = /^(?:com\.google\.antigravity|com\.microsoft\.VSCode(?:Insiders)?)-(\d+)-[a-f0-9]{8}\.sock$/.exec(name);
        if (!entry) continue;
        try { process.kill(Number(entry[1]), 0); } catch (error) {
            const socket = path.join(directory, name);
            if (error.code === 'ESRCH' && fs.lstatSync(socket, { throwIfNoEntry: false })?.isSocket()) {
                try { fs.unlinkSync(socket); } catch { /* Another editor can clean up the same stale socket. */ }
            }
        }
    }
    const address = path.join(directory, `${application}-${process.pid}-${randomBytes(4).toString('hex')}.sock`);
    const server = net.createServer(socket => {
        const editor = focusedEditor();
        socket.on('error', () => socket.destroy());
        socket.end(editor ? JSON.stringify(editor) : undefined);
    });
    server.on('error', () => {});
    server.listen(address, () => {
        try { fs.chmodSync(address, 0o600); } catch { server.close(); }
    });
    context.subscriptions.push({ dispose: () => server.close() });
}

module.exports = { activate };
