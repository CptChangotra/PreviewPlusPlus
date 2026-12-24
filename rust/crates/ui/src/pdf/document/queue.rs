//! Changes to the file, one after the other. Every one names the version it is based on.

use super::{
    PdfDocument,
    changes::{changes_of, is_repeated, merge},
};
use crate::{api::Result, state::Stake};
use leptos::{prelude::*, task::spawn_local};
use model::{
    app::{ApiError, ErrorCode},
    document::FileVersion,
    file::file_name,
    pdf::{PdfEdit, PdfEditRequest, PdfInfo},
};
use std::{
    collections::VecDeque,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
};

enum Job {
    Edit(Box<PdfEdit>),
    Undo,
    Redo,
}

#[derive(Default)]
struct Jobs {
    waiting: VecDeque<(u64, Job)>,
    last_number: u64,
    is_working: bool,
}

/// Shared with the task that works through it, which may outlive the view.
#[derive(Clone, Default)]
pub struct Queue(Arc<Mutex<Jobs>>);

impl Queue {
    fn lock(&self) -> MutexGuard<'_, Jobs> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn is_working(&self) -> bool {
        self.lock().is_working
    }

    /// Returns the number of the job.
    fn push(&self, job: Job) -> u64 {
        let mut jobs = self.lock();
        jobs.last_number += 1;
        let number = jobs.last_number;
        // Holding down an arrow key would otherwise save the file for every step.
        let is_repeated = match (jobs.waiting.back(), &job) {
            (Some((_, Job::Edit(earlier))), Job::Edit(later)) => is_repeated(earlier, later),
            _ => false,
        };
        if is_repeated {
            jobs.waiting.pop_back();
        }
        jobs.waiting.push_back((number, job));
        number
    }

    fn next(&self) -> Option<(u64, Job)> {
        let mut jobs = self.lock();
        let next = jobs.waiting.pop_front();
        jobs.is_working = next.is_some();
        next
    }

    /// Whether somebody has to start working.
    fn start(&self) -> bool {
        !std::mem::replace(&mut self.lock().is_working, true)
    }

    fn clear(&self) {
        let mut jobs = self.lock();
        jobs.waiting.clear();
        jobs.is_working = false;
    }
}

impl PdfDocument {
    pub fn edit(self, edit: PdfEdit) {
        if !self.is_loaded() {
            return;
        }
        self.remember_pictures(&edit);
        let Some(job) = self.enqueue(Job::Edit(Box::new(edit.clone()))) else { return };
        let new = changes_of(&edit, job);
        if !new.is_empty() {
            self.changes.update(|changes| merge(changes, new));
        }
    }

    pub fn undo(self) {
        if self.info.with_untracked(|info| info.as_ref().is_some_and(|info| info.can_undo)) || self.is_working() {
            self.enqueue(Job::Undo);
        }
    }

    pub fn redo(self) {
        if self.info.with_untracked(|info| info.as_ref().is_some_and(|info| info.can_redo)) || self.is_working() {
            self.enqueue(Job::Redo);
        }
    }

    pub(super) fn is_working(self) -> bool {
        self.queue.with_value(Queue::is_working)
    }

    fn is_loaded(self) -> bool {
        self.info.try_with_untracked(Option::is_some).unwrap_or(false)
    }

    fn enqueue(self, job: Job) -> Option<u64> {
        let version = self.info.try_get_untracked()??.version;
        let (queue, path) = (self.queue.try_get_value()?, self.path.try_get_untracked()?);
        let number = queue.push(job);
        if queue.start() {
            spawn_local(self.work(queue, path, version));
        }
        Some(number)
    }

    /// Goes on after the view has been closed, so that the last stroke is not lost.
    async fn work(self, queue: Queue, path: String, mut version: FileVersion) {
        let _hold = self.app.hold(Stake::Words, format!("“{}” is still being saved.", file_name(&path)));
        while let Some((number, job)) = queue.next() {
            let keeps_pages = matches!(&job, Job::Edit(edit) if edit.keeps_pages());
            let is_step = matches!(job, Job::Undo | Job::Redo);
            match self.run(job, &path, &version).await {
                Ok(info) => {
                    version = info.version.clone();
                    let annotations = self.project.annotations(&path).await;
                    // All of this happens before anything is drawn again.
                    self.changes.try_update(|changes| {
                        changes
                            .iter_mut()
                            .filter(|change| change.job <= number)
                            .for_each(|change| change.is_saved = true);
                        // What was drawn before the step may not be true any more.
                        changes.retain(|change| !(is_step && change.is_saved));
                    });
                    self.accept(info, annotations, keeps_pages);
                    if !keeps_pages {
                        self.read_links(&path).await;
                    }
                }
                Err(error) => return self.give_up(&queue, error),
            }
        }
    }

    /// Later changes build on the one that failed, so they go as well.
    fn give_up(self, queue: &Queue, error: ApiError) {
        queue.clear();
        self.changes.try_update(Vec::clear);
        if error.code == ErrorCode::Conflict {
            self.app.fail(
                "Another program has changed this file. Its version is shown now, so please repeat your last change.",
            );
        } else {
            self.app.report(error);
        }
        if self.path.try_get_untracked().is_some() {
            self.refresh();
        }
    }

    async fn run(self, job: Job, path: &str, base: &FileVersion) -> Result<PdfInfo> {
        match job {
            Job::Edit(edit) => self.project.edit_pdf(path, &PdfEditRequest { base: base.clone(), edit: *edit }).await,
            Job::Undo => self.project.undo_pdf(path, base).await,
            Job::Redo => self.project.redo_pdf(path, base).await,
        }
    }
}
