"""Rebuild the demo K-Means centroids offline. No user data or server dependencies."""

import json
from pathlib import Path
from random import Random

from sklearn.cluster import KMeans
from sklearn.metrics import silhouette_score


def train():
    rng = Random(42)
    # Daily spend / daily plan, food share, shopping share, weekend share,
    # fraction of days over the opening plan. All samples are synthetic.
    points = []
    for centre in (
        (0.55, 0.53, 0.08, 0.24, 0.08),
        (0.89, 0.42, 0.16, 0.29, 0.32),
        (1.30, 0.33, 0.30, 0.40, 0.63),
    ):
        for _ in range(100):
            row = [
                min(hi, max(0, rng.gauss(mu, sigma)))
                for mu, sigma, hi in zip(
                    centre, (0.16, 0.10, 0.07, 0.11, 0.13), (2, 1, 1, 1, 1)
                )
            ]
            row[2] = min(row[2], 1 - row[1])
            points.append(row)
    model = KMeans(n_clusters=3, n_init=20, random_state=42).fit(points)
    ordered = sorted(model.cluster_centers_.tolist(), key=lambda c: c[0])
    return {
        "labels": ["saver", "balanced", "impulsive"],
        "centres": [[round(v, 6) for v in row] for row in ordered],
        "synthetic_silhouette": round(silhouette_score(points, model.labels_), 4),
    }


if __name__ == "__main__":
    result = train()
    Path(__file__).with_name("centroids.json").write_text(
        json.dumps(result, indent=2) + "\n"
    )
    print(result)
