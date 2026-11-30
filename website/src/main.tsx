import { StrictMode, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import {
  AppWindowMac,
  Blocks,
  Check,
  ChevronDown,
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

const download = "/releases/Yami-Terminal-0.11.1-arm64.dmg";
const repo = "https://github.com/digkill/YamiTerminal";
const support = "https://www.donationalerts.com/r/digkill";
const screens = [
  {
    id: "puppy-explorer",
    name: "Workspace",
    icon: Terminal,
    title: "A shell for every task.",
    text: "Keep long-running commands in their own tabs. Follow the working directory in the status bar and jump back through folder history.",
    alt: "Puppy Agent running in Yami Terminal with the File Explorer open beside it",
  },
  {
    id: "explorer",
    name: "File explorer",
    icon: FolderTree,
    title: "Your files, beside your shell.",
    text: "Browse the folder tree, rename files, or open one in nano. In an SSH tab the explorer switches to SFTP, with upload and download progress.",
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
    icon: AppWindowMac,
    title: "Native Mac tabs",
    text: "Run a local login shell or start an SSH session in a new tab. Switch between both with familiar Mac shortcuts.",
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
              Version 0.11.1 <i /> Available for macOS
            </a>
            <h1 id="hero-title">
              A native terminal
              <br />
              <em>for your Mac.</em>
            </h1>
            <p>
              Local shells, SSH connections, and a file explorer in one window.
              <br className="desktop-br" /> Built in Swift for the way you work
              on macOS.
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
                Applications.
              </p>
              <DownloadButton />
              <div className="compat">
                v0.11.1 <span>·</span> Apple Silicon <span>·</span> macOS 14+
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
