import React, { useId } from "react";

export const HistorySubtabIcon: React.FC<{ active: boolean; size?: number }> = ({
  active,
  size = 14,
}) => {
  const maskId = useId();

  return (
    <svg
      className="nova-module-tab-icon"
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
                strokeWidth={2.15}
                strokeLinecap="round"
                strokeLinejoin="round"
                d="M12.8 8.2v4.2l2.9 1.6"
              />
              <path
                fill="none"
                stroke="black"
                strokeWidth={4}
                strokeLinecap="round"
                strokeLinejoin="round"
                d="M3.2 4.2v4h4"
              />
            </mask>
          </defs>
          <circle
            cx="12.8"
            cy="12.2"
            r="8.2"
            fill="currentColor"
            mask={`url(#${maskId})`}
          />
          <path
            fill="none"
            stroke="currentColor"
            strokeWidth={1.95}
            strokeLinecap="round"
            strokeLinejoin="round"
            d="M3.2 4.2v4h4"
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
          <path d="M3.2 12a8.8 8.8 0 1 0 2.6-6.25L3.2 8.2" />
          <path d="M3.2 3.8v4.4h4.4" />
          <path d="M12 7.6v4.6l3 1.7" />
        </g>
      )}
    </svg>
  );
};

export const RepeatSubtabIcon: React.FC<{ active: boolean; size?: number }> = ({
  active,
  size = 14,
}) => {
  const maskId = useId();

  return (
    <svg
      className="nova-module-tab-icon"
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
              <g
                fill="none"
                stroke="black"
                strokeWidth={2}
                strokeLinecap="round"
                strokeLinejoin="round"
              >
                <path d="M15.4 6.2l2.6 2.6-2.6 2.6" />
                <path d="M6.4 11.4v-1a1.6 1.6 0 0 1 1.6-1.6h9.6" />
                <path d="M8.6 17.8L6 15.2l2.6-2.6" />
                <path d="M17.6 12.6v1a1.6 1.6 0 0 1-1.6 1.6H6.4" />
              </g>
            </mask>
          </defs>
          <rect
            x="2.5"
            y="3"
            width="19"
            height="18"
            rx="4.8"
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
          <path d="M17 2.5l3.5 3.5L17 9.5" />
          <path d="M3.5 11V9a3 3 0 0 1 3-3h14" />
          <path d="M7 21.5L3.5 18L7 14.5" />
          <path d="M20.5 13v2a3 3 0 0 1-3 3h-14" />
        </g>
      )}
    </svg>
  );
};
