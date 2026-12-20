import prisma from '../config/database.js';

const round2 = (num) => Math.round((num + Number.EPSILON) * 100) / 100;

/**
 * Computes effective weightages for a list of sibling items.
 * If no manual weightages are set (sum <= 0), distributes 100% equally.
 * If manual weightages are set, normalizes proportionally if sum != 100.
 */
export const resolveSiblingWeights = (items) => {
  if (!items || items.length === 0) return [];
  const totalWeight = items.reduce((sum, item) => sum + (Number(item.weightage) || 0), 0);
  if (totalWeight <= 0) {
    const equalWeight = 100 / items.length;
    return items.map(() => equalWeight);
  }
  if (totalWeight <= 100.01) {
    return items.map((item) => Number(item.weightage) || 0);
  }
  return items.map((item) => ((Number(item.weightage) || 0) / totalWeight) * 100);
};

/**
 * Service-level validation for sibling weightages.
 * Allows either 0 (auto equal distribution) or a total <= 100.01 (and warns/rejects > 100).
 */
export const validateSiblingWeightages = (items, entityLabel = 'items') => {
  const weights = (items || []).map((i) => Number(i.weightage) || 0);
  const sum = weights.reduce((a, b) => a + b, 0);
  if (weights.some((w) => w < 0 || w > 100)) {
    return { valid: false, sum, message: `Each ${entityLabel} weightage must be between 0 and 100.` };
  }
  if (sum > 100.01) {
    return { valid: false, sum, message: `Total ${entityLabel} weightage (${round2(sum)}%) cannot exceed 100%.` };
  }
  return { valid: true, sum };
};

/**
 * Level 1: Recalculates Task.progress from its Subtasks (if any) and cascades up.
 */
export const recalculateTaskFromSubtasks = async (taskId) => {
  const task = await prisma.task.findUnique({
    where: { id: taskId },
    include: { subtasks: true },
  });
  if (!task) return null;

  let nextProgress = Number(task.progress) || 0;
  if (task.subtasks && task.subtasks.length > 0) {
    const weights = resolveSiblingWeights(task.subtasks);
    nextProgress = task.subtasks.reduce((acc, sub, idx) => {
      const subProg =
        Number(sub.progress) > 0
          ? Number(sub.progress)
          : sub.isCompleted
            ? 100
            : 0;
      return acc + (subProg * weights[idx]) / 100;
    }, 0);
    nextProgress = Math.min(100, Math.max(0, Math.round(nextProgress)));

    const nextStatus =
      nextProgress >= 100
        ? 'COMPLETED'
        : nextProgress > 0
          ? 'IN_PROGRESS'
          : task.status === 'COMPLETED'
            ? 'IN_PROGRESS'
            : task.status;

    await prisma.task.update({
      where: { id: taskId },
      data: {
        progress: nextProgress,
        status: nextStatus,
        completedDate: nextProgress >= 100 ? task.completedDate || new Date() : null,
      },
    });
  }

  await syncTaskToTimelineHierarchy(taskId, nextProgress);
  return nextProgress;
};

/**
 * Level 2 -> 3 -> 4: Syncs a Task's progress into its TimelineTask(s),
 * rolls up parent TimelineTasks, Phase Versions, Master Timeline, and Project.progress.
 */
export const syncTaskToTimelineHierarchy = async (taskId, explicitProgress = null) => {
  const task = await prisma.task.findUnique({
    where: { id: taskId },
    select: { id: true, progress: true, status: true, projectId: true },
  });
  if (!task) return;

  const taskProgress =
    explicitProgress !== null
      ? Number(explicitProgress)
      : task.status === 'COMPLETED'
        ? 100
        : Number(task.progress) || 0;

  const timelineStatus =
    taskProgress >= 100
      ? 'COMPLETED'
      : taskProgress > 0
        ? 'IN_PROGRESS'
        : 'SCHEDULED';

  const linkedTimelineTasks = await prisma.timelineTask.findMany({
    where: { taskId },
    select: { id: true, timelineVersionId: true, parentTaskId: true },
  });

  if (linkedTimelineTasks.length === 0) {
    // Fallback: still keep Project.progress accurate if project has timelines
    await syncProjectProgressFromTimelinesOrTasks(task.projectId);
    return;
  }

  await prisma.timelineTask.updateMany({
    where: { taskId },
    data: {
      progress: round2(taskProgress),
      timelineStatus,
    },
  });

  const parentIds = new Set(
    linkedTimelineTasks.map((tt) => tt.parentTaskId).filter(Boolean)
  );
  const versionIds = new Set(
    linkedTimelineTasks.map((tt) => tt.timelineVersionId).filter(Boolean)
  );

  // Roll up child TimelineTasks into parent TimelineTask (if nested)
  for (const parentId of parentIds) {
    const parent = await prisma.timelineTask.findUnique({
      where: { id: parentId },
      include: { subtasks: true },
    });
    if (!parent || parent.subtasks.length === 0) continue;

    const weights = resolveSiblingWeights(parent.subtasks);
    const parentProgress = parent.subtasks.reduce(
      (sum, child, idx) => sum + ((Number(child.progress) || 0) * weights[idx]) / 100,
      0
    );
    const roundedParent = round2(Math.min(100, Math.max(0, parentProgress)));
    const parentTimelineStatus =
      roundedParent >= 100
        ? 'COMPLETED'
        : roundedParent > 0
          ? 'IN_PROGRESS'
          : 'SCHEDULED';

    await prisma.timelineTask.update({
      where: { id: parentId },
      data: {
        progress: roundedParent,
        timelineStatus: parentTimelineStatus,
      },
    });

    // Also keep the underlying parent Task model in sync
    await prisma.task.update({
      where: { id: parent.taskId },
      data: {
        progress: Math.round(roundedParent),
        status:
          roundedParent >= 100
            ? 'COMPLETED'
            : roundedParent > 0
              ? 'IN_PROGRESS'
              : 'TODO',
      },
    });

    versionIds.add(parent.timelineVersionId);
  }

  for (const versionId of versionIds) {
    await recalculateVersionProgress(versionId);
  }
};

/**
 * Level 3: Recalculates TimelineVersion.progress from its top-level TimelineTasks.
 */
export const recalculateVersionProgress = async (timelineVersionId) => {
  const version = await prisma.timelineVersion.findUnique({
    where: { id: timelineVersionId },
    include: {
      timelineTasks: {
        where: { parentTaskId: null },
        include: { task: { select: { progress: true, status: true } } },
      },
    },
  });
  if (!version) return 0;

  let versionProgress = 0;
  if (version.timelineTasks.length > 0) {
    const weights = resolveSiblingWeights(version.timelineTasks);
    versionProgress = version.timelineTasks.reduce((sum, tt, idx) => {
      const taskProg =
        Number(tt.progress) > 0
          ? Number(tt.progress)
          : tt.task?.status === 'COMPLETED'
            ? 100
            : Number(tt.task?.progress) || 0;
      return sum + (taskProg * weights[idx]) / 100;
    }, 0);
  }

  const roundedVersionProgress = round2(Math.min(100, Math.max(0, versionProgress)));

  await prisma.timelineVersion.update({
    where: { id: timelineVersionId },
    data: { progress: roundedVersionProgress },
  });

  await recalculateMasterTimelineProgress(version.timelineId);
  return roundedVersionProgress;
};

/**
 * Level 4: Recalculates Timeline.overallProgress from its Phase Versions
 * and syncs Project.progress.
 */
export const recalculateMasterTimelineProgress = async (timelineId) => {
  const timeline = await prisma.timeline.findUnique({
    where: { id: timelineId },
    include: {
      timelineVersions: {
        where: { status: { not: 'ARCHIVED' } },
        orderBy: { versionNumber: 'asc' },
      },
    },
  });
  if (!timeline) return 0;

  let overallProgress = 0;
  if (timeline.timelineVersions.length > 0) {
    const weights = resolveSiblingWeights(timeline.timelineVersions);
    overallProgress = timeline.timelineVersions.reduce((sum, v, idx) => {
      return sum + ((Number(v.progress) || 0) * weights[idx]) / 100;
    }, 0);
  }

  const roundedOverall = round2(Math.min(100, Math.max(0, overallProgress)));

  await prisma.timeline.update({
    where: { id: timelineId },
    data: { overallProgress: roundedOverall },
  });

  await prisma.project.update({
    where: { id: timeline.projectId },
    data: { progress: Math.round(roundedOverall) },
  });

  return roundedOverall;
};

/**
 * Fallback helper: updates Project.progress from Master Timeline if one exists,
 * otherwise from average Task.progress across the project.
 */
export const syncProjectProgressFromTimelinesOrTasks = async (projectId) => {
  const timelines = await prisma.timeline.findMany({
    where: { projectId, status: { not: 'ARCHIVED' } },
    orderBy: [{ isCurrent: 'desc' }, { updatedAt: 'desc' }],
    take: 1,
  });

  if (timelines.length > 0) {
    const overall = await recalculateMasterTimelineProgress(timelines[0].id);
    return Math.round(overall);
  }

  const tasks = await prisma.task.findMany({
    where: { projectId },
    select: { progress: true, status: true },
  });

  if (tasks.length === 0) return 0;
  const avg =
    tasks.reduce(
      (sum, t) => sum + (t.status === 'COMPLETED' ? 100 : Number(t.progress) || 0),
      0
    ) / tasks.length;
  const rounded = Math.round(avg);
  await prisma.project.update({
    where: { id: projectId },
    data: { progress: rounded },
  });
  return rounded;
};
