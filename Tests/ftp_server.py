#!/usr/bin/env python3
# Servidor FTP mínimo para testar o cliente FTP do iXbox360, imitando o FTP do Aurora.
# Uso: ftp_server.py <pasta-raiz> [unix|dos] [slow]
# Escreve a porta na primeira linha da saída. Só escuta em 127.0.0.1.
#   - login xboxftp/xboxftp (qualquer outro: 530)
#   - PASV responde com um IP errado de propósito (10.9.8.7): o cliente tem que usar o IP do controle
#   - "slow": recebe devagar (para testar cancelar no meio)
#   - XDRP: responde 200 e fecha a conexão (o Xbox derrubando a conexão parada)
import os
import socket
import sys
import threading
import time

ROOT = os.path.realpath(sys.argv[1])
STYLE = sys.argv[2] if len(sys.argv) > 2 else "unix"
SLOW = "slow" in sys.argv[3:]
USER, PASSWORD = "xboxftp", "xboxftp"


def resolve(cwd, arg):
    path = arg if arg.startswith("/") else cwd.rstrip("/") + "/" + arg
    parts = []
    for c in path.split("/"):
        if c in ("", "."):
            continue
        if c == "..":
            if parts:
                parts.pop()
            continue
        parts.append(c)
    return "/" + "/".join(parts), os.path.join(ROOT, *parts)


def listing(real):
    lines = []
    for name in sorted(os.listdir(real)):
        full = os.path.join(real, name)
        is_dir = os.path.isdir(full)
        size = 0 if is_dir else os.path.getsize(full)
        if STYLE == "dos":
            lines.append("01-15-24  03:04PM  %s %s" % ("<DIR>         " if is_dir else "%14d" % size, name))
        else:
            lines.append("%s   1 root  root  %10d Jan 15  2024 %s" % ("drwxr-xr-x" if is_dir else "-rw-r--r--", size, name))
    return ("\r\n".join(lines) + ("\r\n" if lines else "")).encode("utf-8")


class Session(threading.Thread):
    def __init__(self, conn):
        super().__init__(daemon=True)
        self.c = conn
        self.f = conn.makefile("rb")
        self.cwd = "/"
        self.user = None
        self.logged = False
        self.pasv = None
        self.rnfr = None

    def send(self, line):
        self.c.sendall((line + "\r\n").encode("utf-8"))

    def accept_data(self):
        s, _ = self.pasv.accept()
        self.pasv.close()
        self.pasv = None
        return s

    def run(self):
        try:
            self.send("220-Bem-vindo")
            self.send("220 Aurora FTP pronto")
            while True:
                raw = self.f.readline()
                if not raw:
                    break
                line = raw.decode("utf-8", "replace").rstrip("\r\n")
                cmd, _, arg = line.partition(" ")
                if not self.handle(cmd.upper(), arg):
                    break
        except OSError:
            pass
        finally:
            self.c.close()

    def handle(self, cmd, arg):
        if cmd == "USER":
            self.user = arg
            self.send("331 Senha?")
        elif cmd == "PASS":
            self.logged = self.user == USER and arg == PASSWORD
            self.send("230 Entrou" if self.logged else "530 Login incorrect")
        elif cmd == "QUIT":
            self.send("221 Tchau")
            return False
        elif cmd == "XDRP":
            self.send("200 Tchau sem avisar")
            return False
        elif not self.logged:
            self.send("530 Not logged in")
        elif cmd in ("TYPE", "NOOP"):
            self.send("200 OK")
        elif cmd == "PWD":
            self.send('257 "%s" is current directory' % self.cwd)
        elif cmd == "CWD":
            virt, real = resolve(self.cwd, arg)
            if os.path.isdir(real):
                self.cwd = virt
                self.send("250 OK")
            else:
                self.send("550 No such directory")
        elif cmd == "PASV":
            self.pasv = socket.socket()
            self.pasv.bind(("127.0.0.1", 0))
            self.pasv.listen(1)
            p = self.pasv.getsockname()[1]
            self.send("227 Entering Passive Mode (10,9,8,7,%d,%d)" % (p // 256, p % 256))
        elif cmd == "LIST":
            _, real = resolve(self.cwd, "")
            self.send("150 Here comes the listing")
            d = self.accept_data()
            d.sendall(listing(real))
            d.close()
            self.send("226 Transfer complete")
        elif cmd == "STOR":
            _, real = resolve(self.cwd, arg)
            if not os.path.isdir(os.path.dirname(real)):
                self.send("553 No such directory")
                return True
            self.send("150 Ok to send data")
            d = self.accept_data()
            with open(real, "wb") as out:
                while True:
                    chunk = d.recv(65536)
                    if not chunk:
                        break
                    out.write(chunk)
                    if SLOW:
                        time.sleep(0.02)
            d.close()
            self.send("226 Transfer complete")
        elif cmd == "RETR":
            _, real = resolve(self.cwd, arg)
            if not os.path.isfile(real):
                self.send("550 No such file")
                return True
            self.send("150 Opening data connection")
            d = self.accept_data()
            try:
                with open(real, "rb") as f:
                    while True:
                        chunk = f.read(65536)
                        if not chunk:
                            break
                        d.sendall(chunk)
            except OSError:
                # o cliente fechou a conexão de dados antes do fim (leu só o cabeçalho)
                d.close()
                self.send("426 Connection closed; transfer aborted")
                if STYLE == "dos":
                    # alguns servidores mandam também o 226 depois do 426
                    self.send("226 Transfer complete")
                return True
            d.close()
            self.send("226 Transfer complete")
        elif cmd == "MKD":
            virt, real = resolve(self.cwd, arg)
            try:
                os.mkdir(real)
                self.send('257 "%s" created' % virt)
            except OSError:
                self.send("550 Create directory operation failed")
        elif cmd == "RMD":
            try:
                os.rmdir(resolve(self.cwd, arg)[1])
                self.send("250 Remove directory operation successful")
            except OSError:
                self.send("550 Remove directory operation failed")
        elif cmd == "DELE":
            try:
                os.remove(resolve(self.cwd, arg)[1])
                self.send("250 Delete operation successful")
            except OSError:
                self.send("550 Delete operation failed")
        elif cmd == "RNFR":
            real = resolve(self.cwd, arg)[1]
            if os.path.exists(real):
                self.rnfr = real
                self.send("350 Ready for RNTO")
            else:
                self.send("550 RNFR command failed")
        elif cmd == "RNTO":
            try:
                os.rename(self.rnfr, resolve(self.cwd, arg)[1])
                self.send("250 Rename successful")
            except (OSError, TypeError):
                self.send("550 Rename failed")
            self.rnfr = None
        else:
            self.send("502 Command not implemented")
        return True


def main():
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", 0))
    srv.listen(8)
    print(srv.getsockname()[1], flush=True)
    while True:
        conn, _ = srv.accept()
        Session(conn).start()


if __name__ == "__main__":
    main()
