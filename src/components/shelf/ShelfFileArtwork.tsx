import React, { useId } from "react";
import { ShelfFileTone } from "../../lib/shelfStore";

function isAudioFile(title: string, mimeType?: string | null): boolean {
  const mime = (mimeType || "").trim().toLowerCase();
  if (mime.startsWith("audio/")) return true;
  return /\.(mp3|wav|flac|aac|ogg|m4a|opus|wma)$/i.test((title || "").trim());
}

const DOC_PALETTES: Record<
  "pdf" | "sheet" | "code" | "doc",
  {
    pageTop: string;
    pageBottom: string;
    pageStroke: string;
    foldFill: string;
    pillTop: string;
    pillBottom: string;
    pillText: string;
    lineFill: string;
  }
> = {
  pdf: {
    pageTop: "#fce7e7",
    pageBottom: "#f4c7c7",
    pageStroke: "rgba(255, 255, 255, 0.55)",
    foldFill: "#e5a9a9",
    pillTop: "#ef4444",
    pillBottom: "#dc2626",
    pillText: "#ffffff",
    lineFill: "rgba(127, 29, 29, 0.16)",
  },
  sheet: {
    pageTop: "#ecfdf5",
    pageBottom: "#ccf5dc",
    pageStroke: "rgba(255, 255, 255, 0.55)",
    foldFill: "#9ee6bc",
    pillTop: "#22c55e",
    pillBottom: "#16a34a",
    pillText: "#ffffff",
    lineFill: "rgba(20, 83, 45, 0.22)",
  },
  code: {
    pageTop: "#242434",
    pageBottom: "#151520",
    pageStroke: "rgba(255, 255, 255, 0.16)",
    foldFill: "#32324a",
    pillTop: "#8b5cf6",
    pillBottom: "#7c3aed",
    pillText: "#ffffff",
    lineFill: "rgba(255, 255, 255, 0.2)",
  },
  doc: {
    pageTop: "#f8fafc",
    pageBottom: "#e2e8f0",
    pageStroke: "rgba(255, 255, 255, 0.55)",
    foldFill: "#cbd5e1",
    pillTop: "#38bdf8",
    pillBottom: "#0284c7",
    pillText: "#ffffff",
    lineFill: "rgba(30, 41, 59, 0.18)",
  },
};

export interface ShelfFileArtworkProps {
  tone: ShelfFileTone;
  badge: string;
  title: string;
  mimeType?: string | null;
}

export const ShelfFileArtwork: React.FC<ShelfFileArtworkProps> = ({
  tone,
  badge,
  title,
  mimeType,
}) => {
  const uid = useId().replace(/:/g, "");
  const gradA = `shelf-ga-${uid}`;
  const gradB = `shelf-gb-${uid}`;

  // 1. Image fallback (no inline dataUrl): Polaroid sunset placeholder
  if (tone === "image") {
    return (
      <div className="nova-shelf-artwork is-tone-image">
        <svg className="nova-shelf-artwork-svg" viewBox="0 0 58 62" fill="none" aria-hidden="true">
          <defs>
            <linearGradient id={gradA} x1="8" y1="8" x2="50" y2="48" gradientUnits="userSpaceOnUse">
              <stop offset="0%" stopColor="#9333ea" />
              <stop offset="55%" stopColor="#ec4899" />
              <stop offset="100%" stopColor="#f59e0b" />
            </linearGradient>
          </defs>
          <rect x="4" y="3" width="50" height="54" rx="8" fill="#f4f3f0" />
          <rect x="9" y="8" width="40" height="38" rx="4" fill={`url(#${gradA})`} />
          <circle cx="29" cy="30" r="6" fill="#fef08a" fillOpacity="0.95" />
          <path d="M9 36h40v6a4 4 0 0 1-4 4H13a4 4 0 0 1-4-4v-6Z" fill="#1e1b4b" fillOpacity="0.82" />
        </svg>
      </div>
    );
  }

  // 2. Media: Vinyl Record Disc (audio) vs Cinema Filmstrip (video)
  if (tone === "media") {
    if (isAudioFile(title, mimeType)) {
      return (
        <div className="nova-shelf-artwork is-tone-media">
          <svg className="nova-shelf-artwork-svg" viewBox="0 0 58 58" fill="none" aria-hidden="true">
            <defs>
              <linearGradient id={gradA} x1="6" y1="6" x2="52" y2="52" gradientUnits="userSpaceOnUse">
                <stop offset="0%" stopColor="#2c2c38" />
                <stop offset="50%" stopColor="#121218" />
                <stop offset="100%" stopColor="#23232e" />
              </linearGradient>
              <linearGradient id={gradB} x1="20" y1="20" x2="38" y2="38" gradientUnits="userSpaceOnUse">
                <stop offset="0%" stopColor="#fb7185" />
                <stop offset="100%" stopColor="#e11d48" />
              </linearGradient>
            </defs>
            <circle cx="29" cy="29" r="26" fill={`url(#${gradA})`} stroke="rgba(255,255,255,0.16)" strokeWidth="1" />
            <circle cx="29" cy="29" r="21" stroke="rgba(255,255,255,0.08)" strokeWidth="0.9" />
            <circle cx="29" cy="29" r="16" stroke="rgba(255,255,255,0.07)" strokeWidth="0.9" />
            <circle cx="29" cy="29" r="10" fill={`url(#${gradB})`} />
            <circle cx="29" cy="29" r="2.8" fill="#121218" />
          </svg>
        </div>
      );
    }

    return (
      <div className="nova-shelf-artwork is-tone-media">
        <svg className="nova-shelf-artwork-svg" viewBox="0 0 64 54" fill="none" aria-hidden="true">
          <defs>
            <linearGradient id={gradA} x1="6" y1="11" x2="58" y2="43" gradientUnits="userSpaceOnUse">
              <stop offset="0%" stopColor="#7c3aed" />
              <stop offset="55%" stopColor="#db2777" />
              <stop offset="100%" stopColor="#f59e0b" />
            </linearGradient>
          </defs>
          <rect x="2" y="3" width="60" height="48" rx="8" fill="#1f1e28" stroke="rgba(255,255,255,0.18)" strokeWidth="1.1" />
          {[9, 20, 31, 42, 53].map((cx) => (
            <React.Fragment key={cx}>
              <rect x={cx - 2} y="6" width="4" height="2.6" rx="0.9" fill="#d4d4dd" fillOpacity="0.72" />
              <rect x={cx - 2} y="45.4" width="4" height="2.6" rx="0.9" fill="#d4d4dd" fillOpacity="0.72" />
            </React.Fragment>
          ))}
          <rect x="6" y="11" width="52" height="32" rx="4" fill={`url(#${gradA})`} />
          <circle cx="32" cy="27" r="9.5" fill="rgba(12, 12, 18, 0.56)" stroke="rgba(255,255,255,0.72)" strokeWidth="1.2" />
          <path d="M29.6 22.8l7 4.2-7 4.2v-8.4Z" fill="#ffffff" />
        </svg>
      </div>
    );
  }

  // 3. Archive / Folder package: Warm golden macOS Folder silhouette
  if (tone === "archive") {
    return (
      <div className="nova-shelf-artwork is-tone-archive">
        <svg className="nova-shelf-artwork-svg" viewBox="0 0 62 52" fill="none" aria-hidden="true">
          <defs>
            <linearGradient id={gradA} x1="31" y1="12" x2="31" y2="49" gradientUnits="userSpaceOnUse">
              <stop offset="0%" stopColor="#fde047" />
              <stop offset="100%" stopColor="#f59e0b" />
            </linearGradient>
          </defs>
          <path
            d="M4 10a5 5 0 0 1 5-5h14.2a4 4 0 0 1 3.1 1.5l2.7 3.4A2 2 0 0 0 30.6 10.6H53a5 5 0 0 1 5 5v26a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5V10Z"
            fill="#d97706"
          />
          <rect
            x="4"
            y="13"
            width="54"
            height="34"
            rx="5.5"
            fill={`url(#${gradA})`}
            stroke="rgba(255,255,255,0.38)"
            strokeWidth="0.9"
          />
          <text
            x="48"
            y="40.5"
            textAnchor="end"
            fill="#78350f"
            fillOpacity="0.82"
            fontSize="7.8"
            fontWeight="800"
            fontFamily="var(--font-mono), monospace"
          >
            {badge}
          </text>
        </svg>
      </div>
    );
  }

  // 4. Document Icons (PDF, Sheet, Code, Doc): Folded corner sheet + neatly inset pill
  const docTone: "pdf" | "sheet" | "code" | "doc" =
    tone === "pdf" || tone === "sheet" || tone === "code" ? tone : "doc";
  const pal = DOC_PALETTES[docTone];

  return (
    <div className={`nova-shelf-artwork is-tone-${docTone}`}>
      <svg className="nova-shelf-artwork-svg" viewBox="0 0 52 62" fill="none" aria-hidden="true">
        <defs>
          <linearGradient id={gradA} x1="8" y1="2" x2="44" y2="58" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stopColor={pal.pageTop} />
            <stop offset="100%" stopColor={pal.pageBottom} />
          </linearGradient>
          <linearGradient id={gradB} x1="11" y1="37" x2="41" y2="51" gradientUnits="userSpaceOnUse">
            <stop offset="0%" stopColor={pal.pillTop} />
            <stop offset="100%" stopColor={pal.pillBottom} />
          </linearGradient>
        </defs>

        <path
          d="M10 3h22l12 12v40a4 4 0 0 1-4 4H10a4 4 0 0 1-4-4V7a4 4 0 0 1 4-4Z"
          fill={`url(#${gradA})`}
          stroke={pal.pageStroke}
          strokeWidth="1"
        />
        <path d="M32 3v9a3 3 0 0 0 3 3h9L32 3Z" fill={pal.foldFill} />

        {docTone === "code" && (
          <>
            <rect x="12" y="13" width="14" height="2.6" rx="1.3" fill="#a78bfa" />
            <rect x="12" y="19" width="22" height="2.6" rx="1.3" fill="#38bdf8" />
            <rect x="16" y="25" width="16" height="2.6" rx="1.3" fill="#4ade80" />
          </>
        )}

        {docTone === "sheet" && (
          <>
            <rect x="12" y="13" width="24" height="15" rx="2" stroke={pal.lineFill} strokeWidth="1.4" />
            <line x1="22" y1="13" x2="22" y2="28" stroke={pal.lineFill} strokeWidth="1.3" />
            <line x1="12" y1="20.5" x2="36" y2="20.5" stroke={pal.lineFill} strokeWidth="1.3" />
          </>
        )}

        {(docTone === "pdf" || docTone === "doc") && (
          <>
            <rect x="12" y="14" width="15" height="2.6" rx="1.3" fill={pal.lineFill} />
            <rect x="12" y="20" width="24" height="2.6" rx="1.3" fill={pal.lineFill} />
            <rect x="12" y="26" width="18" height="2.6" rx="1.3" fill={pal.lineFill} />
          </>
        )}

        <rect x="10" y="37" width="32" height="14" rx="3.5" fill={`url(#${gradB})`} />
        <text
          x="26"
          y="46.8"
          textAnchor="middle"
          fill={pal.pillText}
          fontSize="8.2"
          fontWeight="800"
          fontFamily="var(--font-mono), monospace"
          letterSpacing="0.04em"
        >
          {badge}
        </text>
      </svg>
    </div>
  );
};
