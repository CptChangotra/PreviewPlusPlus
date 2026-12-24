//! Signatures that are kept for the next time.

use super::App;
use crate::api;
use leptos::{prelude::*, task::spawn_local};
use model::pdf::{NewSignature, SavedSignature};
use uuid::Uuid;

#[derive(Clone, Copy)]
pub struct Signatures {
    /// The latest first. `None` until they have been fetched.
    list: RwSignal<Option<Vec<SavedSignature>>>,
    is_asked: StoredValue<bool>,
}

impl Signatures {
    pub fn new() -> Self {
        Self { list: RwSignal::new(None), is_asked: StoredValue::new(false) }
    }
}

impl App {
    /// The first call fetches them.
    pub fn saved_signatures(self) -> Vec<SavedSignature> {
        let was_asked = self.signatures.is_asked.try_update_value(|is_asked| std::mem::replace(is_asked, true));
        if was_asked == Some(false) {
            spawn_local(async move { drop(self.known_signatures().await) });
        }
        self.signatures.list.get().unwrap_or_default()
    }

    pub async fn known_signatures(self) -> Vec<SavedSignature> {
        if let Some(known) = self.signatures.list.get_untracked() {
            return known;
        }
        match api::signatures().await {
            Ok(signatures) => {
                self.signatures.list.set(Some(signatures.clone()));
                signatures
            }
            Err(error) => {
                self.report(error);
                Vec::new()
            }
        }
    }

    /// Keeps a signature and says so. If that fails, it can be used until the window closes.
    pub async fn save_signature(self, new: NewSignature) -> SavedSignature {
        let saved = match api::add_signature(&new).await {
            Ok(saved) => {
                self.tell(format!("Saved signature “{}”", saved.name));
                saved
            }
            Err(_) => {
                self.fail(format!("Could not save signature “{}”. You can use it until you quit.", new.name));
                SavedSignature { id: Uuid::new_v4(), name: new.name, png: new.png }
            }
        };
        self.signatures.list.update(|list| list.get_or_insert_default().insert(0, saved.clone()));
        saved
    }

    pub fn delete_signature(self, id: Uuid) {
        self.signatures.list.update(|list| list.iter_mut().for_each(|list| list.retain(|known| known.id != id)));
        spawn_local(async move {
            if let Err(error) = api::delete_signature(id).await {
                self.report(error);
            }
        });
    }
}
