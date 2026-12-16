import { StrictMode, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import {
  AppWindowMac,
  Blocks,
  Check,
  ChevronDown,
  Command,
  Files,
  PanelsTopLeft,
  Download,
  ExternalLink,
  FolderTree,
  Heart,
  Image as ImageIcon,
  KeyRound,
  Maximize2,
  Palette,
  ShieldCheck,
  Terminal,
  X,
} from "lucide-react";
import { Button } from "@/components/ui/button";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import "./styles.css";

const version = "0.12.1";
const download = `/releases/Yami-Terminal-${version}-arm64.dmg`;
const repo = "https://github.com/digkill/YamiTerminal";
const support = "https://www.donationalerts.com/r/digkill";
const screens = [
  {
    id: "puppy-explorer",
    name: "Workspace",
    icon: Terminal,
    title: "A shell for every task.",
    text: "Click + for a local tab. Right-click or Control-click + to start an SSH connection or choose a saved profile. Follow the working directory in the status bar and jump back through folder history.",
    alt: "Puppy Agent running in Yami Terminal with the File Explorer open beside it",
  },
  {
    id: "explorer",
    name: "File explorer",
    icon: FolderTree,
    title: "Your files, beside your shell.",
    text: "Drag files between Finder and the SFTP explorer to upload or download them. Jump to a remote path, or follow a remote shell that reports its working directory. Drop a file into the terminal to insert its path.",
    alt: "The Yami Terminal file explorer beside a development shell",
  },
  {
    id: "themes",
    name: "Appearance",
    icon: Palette,
    title: "Make the window yours.",
    text: "Start with Catppuccin Mocha or switch to Ubuntu. Adjust the font, background, and keyword highlighting in Settings.",
    alt: "Native Yami Terminal appearance settings with theme and font controls",
  },
] as const;
const features = [
  {
    icon: PanelsTopLeft,
    title: "Named workspaces",
    text: "Save a window with its tabs, split panes, working folders and SSH profiles. Reopen it by name in a separate window.",
  },
  {
    icon: Command,
    title: "Command palette",
    text: "Press ⇧⌘P and type a command, workspace or SSH profile name. Use the arrow keys to choose a result and Return to open it.",
  },
  {
    icon: Files,
    title: "File icons in shell output",
    text: "Give Swift files, images and other file types their own icons in ls output. Highlight familiar folders like Downloads and src. Each option has its own switch in Settings → Experimental. Both start off.",
  },
  {
    icon: AppWindowMac,
    title: "Tabs and split panes",
    text: "Press ⌘D for side-by-side shells or ⇧⌘D to stack them. A local split opens in the same folder. An SSH split starts a second connection to the same host.",
  },
  {
    icon: KeyRound,
    title: "Saved SSH profiles",
    text: "Group hosts, choose an identity file, and reuse another profile as a jump host. Save passwords and key passphrases in Keychain.",
  },
  {
    icon: ImageIcon,
    title: "Images in the terminal",
    text: "Preview images from compatible tools like Codex CLI. Open web links and local file links directly from terminal output.",
  },
];
function Brand() {
  return (
    <a className="brand" href="#top" aria-label="Yami Terminal home">
      <img src="/images/icon.png" alt="" width="36" height="36" />
      <span>
        Yami <b>Terminal</b>
      </span>
    </a>
  );
}
function DownloadButton({ small = false }: { small?: boolean }) {
  return (
    <Button asChild className={small ? "download small" : "download"}>
      <a href={download} download>
        <Download size={17} aria-hidden="true" />
        {small ? "Download" : "Download for Mac"}
      </a>
    </Button>
  );
}
function App() {
  const [screen, setScreen] = useState<string>(screens[0].id);
  const [zoom, setZoom] = useState<(typeof screens)[number]>(screens[0]);
  const dialog = useRef<HTMLDialogElement>(null);
  function enlarge(item: (typeof screens)[number]) {
    setZoom(item);
    dialog.current?.showModal();
  }
  return (
    <>
      <header id="top">
        <div className="bar wrap">
          <Brand />
          <nav aria-label="Main navigation">
            <a href="#features">Features</a>
            <a href="#gallery">Gallery</a>
            <a href="#install">Installation</a>
          </nav>
          <DownloadButton small />
        </div>
      </header>
      <main>
        <section className="hero" aria-labelledby="hero-title">
          <div className="sky" aria-hidden="true" />
          <div className="hero-copy wrap">
            <a className="release" href="#install">
              <span className="release-light" />
              Version {version} <i /> Available for macOS
            </a>
            <h1 id="hero-title">
              A native terminal
              <br />
              <em>for your Mac.</em>
            </h1>
            <p>
              Split a shell, connect over SSH, and save the whole workspace.
              <br className="desktop-br" /> A native Swift terminal with a file explorer for local and remote files.
            </p>
            <div className="actions">
              <DownloadButton />
              <Button asChild variant="outline" className="secondary">
                <a href="#gallery">
                  Explore the app <ChevronDown size={16} />
                </a>
              </Button>
            </div>
            <div className="compat">
              Apple Silicon <span>·</span> macOS 14+ <span>·</span> Free &amp;
              open source
            </div>
          </div>
          <div className="showcase wrap">
            <button
              className="hero-screen"
              onClick={() => enlarge(screens[0])}
              aria-label="Enlarge the Yami Terminal workspace screenshot"
            >
              <img
                src={"/images/" + screens[0].id + ".webp"}
                alt={screens[0].alt}
                fetchPriority="high"
              />
              <span className="zoom">
                <Maximize2 size={17} />
              </span>
            </button>
            <div className="screen-caption">
              <span className="swatches">
                <i />
                <i />
                <i />
              </span>
              Puppy Agent <span> / </span> File Explorer
            </div>
          </div>
        </section>
        <section id="features" className="wrap features">
          <div className="section-label">
            <Blocks />
            Features
          </div>
          <h2>More room to work.</h2>
          <div className="feature-grid">
            {features.map(({ icon: Icon, title, text }) => (
              <article key={title}>
                <div className="iconbox">
                  <Icon size={23} />
                </div>
                <h3>{title}</h3>
                <p>{text}</p>
              </article>
            ))}
          </div>
        </section>
        <section id="gallery" className="gallery">
          <div className="wrap">
            <div className="section-label">
              <AppWindowMac />
              Gallery
            </div>
            <h2>Inside Yami Terminal.</h2>
            <Tabs
              value={screen}
              onValueChange={setScreen}
              className="gallery-tabs"
            >
              <TabsList className="tabs" aria-label="Application screenshots">
                {screens.map(({ id, name, icon: Icon }) => (
                  <TabsTrigger key={id} value={id} className="tab">
                    <Icon size={16} />
                    {name}
                  </TabsTrigger>
                ))}
              </TabsList>
              {screens.map((item) => (
                <TabsContent key={item.id} value={item.id} className="panel">
                  <button
                    className={"gallery-screen " + item.id}
                    onClick={() => enlarge(item)}
                    aria-label={"Enlarge " + item.name + " screenshot"}
                  >
                    <img
                      src={"/images/" + item.id + ".webp"}
                      alt={item.alt}
                      loading="lazy"
                    />
                    <span className="zoom">
                      <Maximize2 size={17} />
                    </span>
                  </button>
                  <div className="gallery-caption">
                    <h3>{item.title}</h3>
                    <p>{item.text}</p>
                  </div>
                </TabsContent>
              ))}
            </Tabs>
          </div>
        </section>
        <section id="install" className="wrap install">
          <div className="install-card">
            <div>
              <div className="section-label">
                <Download />
                Installation
              </div>
              <h2>Get Yami Terminal.</h2>
              <p>
                Download the disk image, open it, and drag Yami Terminal into
                Applications. To check for the next release, choose Yami Terminal → Check for Updates…
              </p>
              <DownloadButton />
              <div className="compat">
                v{version} <span>·</span> Apple Silicon <span>·</span> macOS 14+
              </div>
            </div>
            <ul>
              <li>
                <ShieldCheck />
                <div>
                  <strong>Notarized by Apple</strong>
                  <span>Signed by MEDIARAIS, OOO</span>
                </div>
              </li>
              <li>
                <Check />
                <div>
                  <strong>Free under the MIT license</strong>
                  <a href={repo}>
                    View source on GitHub <ExternalLink size={13} />
                  </a>
                </div>
              </li>
              <li>
                <Heart />
                <div>
                  <strong>Support development</strong>
                  <a href={support}>
                    Leave a tip for the author <ExternalLink size={13} />
                  </a>
                </div>
              </li>
            </ul>
          </div>
        </section>
      </main>
      <footer className="wrap">
        <Brand />
        <span>
          © 2026 Vitaliy Edifanov ·{" "}
          <a href="https://mediarise.org">MediaRise.org</a>
        </span>
        <a href={repo}>
          GitHub <ExternalLink size={13} />
        </a>
      </footer>
      <dialog
        className="lightbox"
        ref={dialog}
        onClick={(e) => {
          if (e.target === dialog.current) dialog.current.close();
        }}
        aria-label={zoom.name + " screenshot"}
      >
        <div>
          <div className="lightbar">
            <span>{zoom.name}</span>
            <button
              aria-label="Close screenshot"
              onClick={() => dialog.current?.close()}
            >
              <X size={22} />
            </button>
          </div>
          <img src={"/images/" + zoom.id + ".webp"} alt={zoom.alt} />
        </div>
      </dialog>
    </>
  );
}
createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
