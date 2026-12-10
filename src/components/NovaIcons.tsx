import React, { useId } from "react";
import { AGENT_BRAND_LOGO_PATHS } from "../agents/registry";
import type { AgentDescriptor, AgentProvider } from "../types";

export { AGENT_BRAND_LOGO_PATHS };

export interface NovaTwoStageIconProps {
  active: boolean;
  size?: number;
  className?: string;
}

export type NovaIconName =
  | "agents"
  | "chat"
  | "calendar"
  | "shelf"
  | "dev"
  | "history"
  | "repeat"
  | "ghost";

export interface AgentBrandIconProps {
  descriptor?: Pick<AgentDescriptor, "id" | "iconPath">;
  provider?: AgentProvider;
  className?: string;
}

export const AgentBrandIcon: React.FC<AgentBrandIconProps> = ({
  descriptor,
  provider,
  className = "",
}) => {
  const id = descriptor?.id ?? provider ?? "agy";
  const src = descriptor?.iconPath || AGENT_BRAND_LOGO_PATHS[id];
  return (
    <img
      src={src}
      className={`agent-brand-icon is-${id.replace(/_/g, "-")} ${className}`.trim()}
      alt=""
      aria-hidden="true"
    />
  );
};

function iconSvgClassName(className?: string): string {
  return className ? `nova-module-tab-icon ${className}` : "nova-module-tab-icon";
}

export const AgentModuleIcon: React.FC<NovaTwoStageIconProps> = ({
  active,
  size = 14,
  className,
}) => {
  const maskId = useId();

  return (
    <svg
      className={iconSvgClassName(className)}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      aria-hidden="true"
    >
      {active ? (
        <>
          <defs>
            <mask id={maskId}>
              <rect width="24" height="24" fill="white" />
              <path
                fill="none"
                stroke="black"
                strokeWidth={2.1}
                strokeLinecap="round"
                strokeLinejoin="round"
                d="M7.6 9.3l3.1 2.6-3.1 2.6"
              />
              <path
                fill="none"
                stroke="black"
                strokeWidth={2.1}
                strokeLinecap="round"
                d="M12.3 14.7h4.2"
              />
            </mask>
          </defs>
          <rect
            x="2.75"
            y="3.25"
            width="18.5"
            height="17.5"
            rx="4.75"
            fill="currentColor"
            mask={`url(#${maskId})`}
          />
        </>
      ) : (
        <g
          fill="none"
          stroke="currentColor"
          strokeWidth={1.85}
          strokeLinecap="round"
          strokeLinejoin="round"
        >
          <rect x="3" y="3.5" width="18" height="17" rx="4.75" />
          <path d="M7.6 9.3l3.1 2.6-3.1 2.6" />
          <path d="M12.3 14.7h4.2" />
        </g>
      )}
    </svg>
  );
};

export const ChatModuleIcon: React.FC<NovaTwoStageIconProps> = ({
  active,
  size = 14,
  className,
}) => (
  <svg
    className={iconSvgClassName(className)}
    width={size}
    height={size}
    viewBox="0 0 24 24"
    aria-hidden="true"
  >
    {active ? (
      <path
        fill="currentColor"
        d="M5 2.5A2.5 2.5 0 0 0 2.5 5v15.4a.85.85 0 0 0 1.45.6l3.35-3.35A.5.5 0 0 1 7.65 17.5H19A2.5 2.5 0 0 0 21.5 15V5A2.5 2.5 0 0 0 19 2.5H5Z"
      />
    ) : (
      <path
        fill="none"
        stroke="currentColor"
        strokeWidth={1.85}
        strokeLinecap="round"
        strokeLinejoin="round"
        d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"
      />
    )}
  </svg>
);

export const CalendarModuleIcon: React.FC<NovaTwoStageIconProps> = ({
  active,
  size = 14,
  className,
}) => (
  <svg
    className={iconSvgClassName(className)}
    width={size}
    height={size}
    viewBox="0 0 24 24"
    aria-hidden="true"
  >
    {active ? (
      <>
        <path
          fill="none"
          stroke="currentColor"
          strokeWidth={2.1}
          strokeLinecap="round"
          d="M8 2.25v3M16 2.25v3"
        />
        <path
          fill="currentColor"
          d="M5.5 4.5H18.5A2.5 2.5 0 0 1 21 7V9.3H3V7A2.5 2.5 0 0 1 5.5 4.5Z"
        />
        <path
          fill="currentColor"
          fillRule="evenodd"
          clipRule="evenodd"
          d="M3 10.8H21V19A2.5 2.5 0 0 1 18.5 21.5H5.5A2.5 2.5 0 0 1 3 19V10.8ZM7 13.2H9.2V15.4H7V13.2ZM10.9 13.2H13.1V15.4H10.9V13.2ZM14.8 13.2H17V15.4H14.8V13.2ZM7 16.9H9.2V19.1H7V16.9ZM10.9 16.9H13.1V19.1H10.9V16.9Z"
        />
      </>
    ) : (
      <g
        fill="none"
        stroke="currentColor"
        strokeWidth={1.85}
        strokeLinecap="round"
        strokeLinejoin="round"
      >
        <path d="M8 2.5v3.5M16 2.5v3.5" />
        <rect x="3" y="4.5" width="18" height="17" rx="2.5" />
        <path d="M3 10h18" />
        <circle cx="8" cy="14.2" r="0.95" fill="currentColor" stroke="none" />
        <circle cx="12" cy="14.2" r="0.95" fill="currentColor" stroke="none" />
        <circle cx="16" cy="14.2" r="0.95" fill="currentColor" stroke="none" />
        <circle cx="8" cy="18" r="0.95" fill="currentColor" stroke="none" />
        <circle cx="12" cy="18" r="0.95" fill="currentColor" stroke="none" />
      </g>
    )}
  </svg>
);

export const HistorySubtabIcon: React.FC<NovaTwoStageIconProps> = ({
  active,
  size = 14,
  className,
}) => {
  const maskId = useId();

  return (
    <svg
      className={iconSvgClassName(className)}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      aria-hidden="true"
    >
      {active ? (
        <>
          <defs>
            <mask id={maskId}>
              <rect width="24" height="24" fill="white" />
              <path
                fill="none"
                stroke="black"
                strokeWidth={2}
                strokeLinecap="round"
                d="M7.6 12h8.8M7.6 15.8h5.6"
              />
            </mask>
          </defs>
          <path
            fill="currentColor"
            d="M7 3.2h10a2 2 0 0 1 2 1.6H5a2 2 0 0 1 2-1.6Z"
          />
          <rect
            x="3.5"
            y="6.6"
            width="17"
            height="14"
            rx="2.6"
            fill="currentColor"
            mask={`url(#${maskId})`}
          />
        </>
      ) : (
        <g
          fill="none"
          stroke="currentColor"
          strokeWidth={1.85}
          strokeLinecap="round"
          strokeLinejoin="round"
        >
          <path d="M6.5 4.2h11" />
          <rect x="3.75" y="7" width="16.5" height="13.25" rx="2.5" />
          <path d="M7.8 11.8h8.4M7.8 15.4h5.4" />
        </g>
      )}
    </svg>
  );
};

export const RepeatSubtabIcon: React.FC<NovaTwoStageIconProps> = ({
  active,
  size = 14,
  className,
}) => (
  <svg
    className={iconSvgClassName(className)}
    width={size}
    height={size}
    viewBox="0 0 24 24"
    aria-hidden="true"
  >
    {active ? (
      <>
        <path
          fill="none"
          stroke="currentColor"
          strokeWidth={2.9}
          strokeLinecap="round"
          d="M4.2 11.2V9.2a3.2 3.2 0 0 1 3.2-3.2h9.2"
        />
        <path fill="currentColor" d="M16 2.3l4.6 3.7L16 9.7Z" />
        <path
          fill="none"
          stroke="currentColor"
          strokeWidth={2.9}
          strokeLinecap="round"
          d="M19.8 12.8v2a3.2 3.2 0 0 1-3.2 3.2H7.4"
        />
        <path fill="currentColor" d="M8 21.7L3.4 18 8 14.3Z" />
        <circle cx="12" cy="12" r="1.6" fill="currentColor" />
      </>
    ) : (
      <g
        fill="none"
        stroke="currentColor"
        strokeWidth={1.85}
        strokeLinecap="round"
        strokeLinejoin="round"
      >
        <path d="M16.5 2.8l3.3 3.2-3.3 3.2" />
        <path d="M4.2 11V9a3 3 0 0 1 3-3h12.2" />
        <path d="M7.5 21.2L4.2 18l3.3-3.2" />
        <path d="M19.8 13v2a3 3 0 0 1-3 3H4.6" />
      </g>
    )}
  </svg>
);

export const GhostToggleIcon: React.FC<NovaTwoStageIconProps> = ({
  active,
  size = 13,
  className,
}) => {
  const maskId = useId();

  return (
    <svg
      className={iconSvgClassName(className)}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      aria-hidden="true"
    >
      {active ? (
        <>
          <defs>
            <mask id={maskId}>
              <rect width="24" height="24" fill="white" />
              <circle cx="9.25" cy="10.25" r="1.45" fill="black" />
              <circle cx="14.75" cy="10.25" r="1.45" fill="black" />
            </mask>
          </defs>
          <path
            d="M12 2a8 8 0 0 0-8 8v12l3-3 2.5 2.5L12 19l2.5 2.5L17 19l3 3V10a8 8 0 0 0-8-8z"
            fill="currentColor"
            stroke="currentColor"
            strokeWidth={1.75}
            strokeLinecap="round"
            strokeLinejoin="round"
            mask={`url(#${maskId})`}
          />
        </>
      ) : (
        <path
          d="M9 10h.01M15 10h.01M12 2a8 8 0 0 0-8 8v12l3-3 2.5 2.5L12 19l2.5 2.5L17 19l3 3V10a8 8 0 0 0-8-8z"
          stroke="currentColor"
          strokeWidth={1.85}
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      )}
    </svg>
  );
};

export const ShelfModuleIcon: React.FC<NovaTwoStageIconProps> = ({
  active,
  size = 14,
  className,
}) => (
  <svg
    className={iconSvgClassName(className)}
    width={size}
    height={size}
    viewBox="0 0 24 24"
    aria-hidden="true"
  >
    {active ? (
      <path
        fill="currentColor"
        d="M4.2 4.5h5.2a2.2 2.2 0 0 1 1.75.88l1.2 1.62H19.5A2.5 2.5 0 0 1 22 9.5v8.25A2.5 2.5 0 0 1 19.5 20.25h-15A2.5 2.5 0 0 1 2 17.75V6.7A2.2 2.2 0 0 1 4.2 4.5Z"
      />
    ) : (
      <path
        fill="none"
        stroke="currentColor"
        strokeWidth={1.85}
        strokeLinecap="round"
        strokeLinejoin="round"
        d="M20 20a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 4.9A2 2 0 0 0 7.93 4H4a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2Z"
      />
    )}
  </svg>
);

export const DevModuleIcon: React.FC<NovaTwoStageIconProps> = ({
  active,
  size = 14,
  className,
}) => {
  const maskId = useId();
  return (
    <svg
      className={iconSvgClassName(className)}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      aria-hidden="true"
    >
      {active ? (
        <>
          <defs>
            <mask id={maskId}>
              <rect width="24" height="24" fill="white" />
              <path
                fill="none"
                stroke="black"
                strokeWidth={2}
                strokeLinecap="round"
                strokeLinejoin="round"
                d="M9.5 9.2 6.8 12l2.7 2.8M14.5 9.2l2.7 2.8-2.7 2.8M12.8 8.6l-1.6 6.8"
              />
            </mask>
          </defs>
          <rect
            x="2.8"
            y="3.4"
            width="18.4"
            height="17.2"
            rx="4.2"
            fill="currentColor"
            mask={`url(#${maskId})`}
          />
        </>
      ) : (
        <g
          fill="none"
          stroke="currentColor"
          strokeWidth={1.85}
          strokeLinecap="round"
          strokeLinejoin="round"
        >
          <path d="M8.5 8 4.5 12l4 4" />
          <path d="M15.5 8l4 4-4 4" />
          <path d="M13.5 6.5 10.5 17.5" />
        </g>
      )}
    </svg>
  );
};

const NOVA_ICON_MAP: Record<NovaIconName, React.FC<NovaTwoStageIconProps>> = {
  agents: AgentModuleIcon,
  chat: ChatModuleIcon,
  calendar: CalendarModuleIcon,
  shelf: ShelfModuleIcon,
  dev: DevModuleIcon,
  history: HistorySubtabIcon,
  repeat: RepeatSubtabIcon,
  ghost: GhostToggleIcon,
};

export interface NovaIconProps extends NovaTwoStageIconProps {
  name: NovaIconName;
}

export const NovaIcon: React.FC<NovaIconProps> = ({
  name,
  active,
  size,
  className,
}) => {
  const Component = NOVA_ICON_MAP[name];
  return <Component active={active} size={size} className={className} />;
};
