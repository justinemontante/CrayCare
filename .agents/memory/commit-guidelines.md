# Commit Guidelines & Excluded Files

## Rules for Commits:
1. **Never commit sensor mock codes (`PH_MOCK`, `TURB_MOCK`, etc.):**
   - Mock codes used for testing (e.g., simulation of pH, turbidity, or DO) must never be committed to production ESP code (`esp/CrayCare/src/main.cpp` and `esp/CrayCare/src/main_no_ph.cpp`).
   - If mock code was used during testing, revert it to real sensor reads or keep it strictly local/unstaged before committing.

2. **Never commit manuscript / report documents & generator scripts:**
   - Word documents (`*.docx`), thesis/study drafts, extracted table JSON files, mortality charts (`*.png`), and Python generation scripts (`build_*.py`, `generate_*.py`, etc.) must never be committed to Git.
   - These are ignored in `.gitignore`. Keep all commits strictly focused on application and firmware code.
