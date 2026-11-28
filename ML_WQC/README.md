# CrayCare Water Quality Classification

## Train the model

Run the single training script from this folder:

```powershell
py train_wqc.py
```

The script saves the trained model (`wqc_random_forest.joblib`) and evaluation report (`model_evaluation_report.json`) in `model/`, and exports the same 3-class forest to `../functions/backend/water_quality_classification/wqc_random_forest.json`. Each export is labeled `wqc-rf-v5-3class`. Training does not deploy the Cloud Function to Firebase.

## Automated tests

Run the automated model test suite:

```powershell
py run_automated_tests.py
```

## Data and evaluation

- `datasets/craycare_water_quality_dataset.csv` is the master dataset containing observed `IoT Sensor Reading` rows alongside benchmark/baseline scenarios.
- Model features: `temperature`, `ph_level`, `dissolved_oxygen`, `turbidity`, and the engineered interaction feature `do_temp_ratio` (`dissolved_oxygen / temperature`).
- The Random Forest is a 3-class classifier predicting `Critical` (`0`), `Poor` (`1`), and `Optimal` (`2`) directly.
- `build_standards_scenarios()` in `train_wqc.py` generates standards-based Optimal, Poor, and Critical boundary scenarios for **training/fitting only** so the forest learns the exact aquaculturist-approved threshold cutoffs.
- Validation and holdout sets use chronological splits of observed `IoT Sensor Reading` rows only (70/15/15 split with a 2-hour temporal gap); synthetic/generated scenarios are excluded from evaluation.
- The output report separates observed and scenario counts and includes per-class metrics and confusion matrices.
- Labels follow the approved sensor ranges (`derive_rule_labels`), so evaluation measures agreement with those range-derived labels rather than independent crayfish health outcomes.

The deployed classifier in `functions/backend/water_quality_classification/classifier.js` records `model_version` (`wqc-rf-v5-3class`) with each classification result so predictions remain traceable to the trained model.
