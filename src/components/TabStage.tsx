import React, { useRef } from "react";

export interface TabStageProps {
  stageKey: string;
  className: string;
  children: React.ReactNode;
}

export const TabStage: React.FC<TabStageProps> = ({
  stageKey,
  className,
  children,
}) => {
  const initialKeyRef = useRef(stageKey);
  const hasSwitchedRef = useRef(false);
  if (stageKey !== initialKeyRef.current) {
    hasSwitchedRef.current = true;
  }

  return (
    <div
      key={stageKey}
      className={`${className}${hasSwitchedRef.current ? " is-entering" : ""}`}
    >
      {children}
    </div>
  );
};
