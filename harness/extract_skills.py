#!/usr/bin/env python3
"""Proposes candidate skills for the user to classify, for Set B (brief 7.1).

Set B needs negatives as well as positives, and asking someone to list what they cannot do
produces a list with no end. Ticking names taken from the market works instead.

An earlier version mined the names out of the posting text itself and drowned in noise: scraped
pages are full of capitalised words that are only orthography ("We", "Description", "United"),
and no amount of filtering separated those from technology names reliably. So the candidates are
a curated list of IT skills, and the corpus decides which of them this market actually asks for.

The user labels every one. This only proposes.
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CORPUS = ROOT / "datasets" / "setD" / "corpus.jsonl"
OUT = ROOT / "datasets" / "setB" / "candidate-skills.json"

CATALOGUE = {
    "Languages": ["Python", "JavaScript", "TypeScript", "Java", "C++", "C#", "Go", "Golang",
                  "Rust", "Ruby", "PHP", "Swift", "Kotlin", "Scala", "R", "SQL", "Bash"],
    "Web and mobile": ["React", "Next.js", "Vue", "Angular", "Node.js", "Django", "Flask",
                       "FastAPI", "Rails", "Laravel", "Spring", "SwiftUI", "React Native",
                       "Flutter", "HTML", "CSS", "Tailwind"],
    "Data and ML": ["PyTorch", "TensorFlow", "Keras", "scikit-learn", "pandas", "NumPy",
                    "OpenCV", "YOLO", "Hugging Face", "XGBoost", "Spark", "Airflow", "dbt",
                    "Databricks", "Snowflake", "BigQuery", "Tableau", "Power BI"],
    "AI systems": ["LLM", "RAG", "LangChain", "LangGraph", "vector database", "ChromaDB",
                   "Pinecone", "prompt engineering", "fine-tuning", "Core ML", "MLX",
                   "computer vision", "NLP", "time series forecasting", "recommendation systems"],
    "Infrastructure": ["Docker", "Kubernetes", "Terraform", "AWS", "GCP", "Azure", "CI/CD",
                       "Jenkins", "GitHub Actions", "Linux", "Nginx", "Kafka", "RabbitMQ",
                       "Redis", "Elasticsearch", "gRPC", "microservices"],
    "Databases": ["PostgreSQL", "MySQL", "MongoDB", "DynamoDB", "SQLite", "Cassandra"],
    "Practice": ["Git", "unit testing", "code review", "Agile", "Scrum", "technical writing",
                 "mentoring", "on-call", "system design", "REST API", "GraphQL", "security"],
}


def main(minimum_postings=2):
    rows = [json.loads(line) for line in CORPUS.read_text(encoding="utf-8").split("\n") if line.strip()]
    texts = [row["text"] for row in rows]

    candidates = []
    for group, skills in CATALOGUE.items():
        for skill in skills:
            # Word-boundary match so "Go" does not hit "Google" and "R" does not hit everything.
            pattern = re.compile(rf"(?<![A-Za-z0-9]){re.escape(skill)}(?![A-Za-z0-9])", re.I)
            count = sum(1 for text in texts if pattern.search(text))
            if count >= minimum_postings:
                candidates.append({"skill": skill, "group": group, "postings": count})

    candidates.sort(key=lambda c: (-c["postings"], c["skill"]))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(candidates, indent=2) + "\n")
    print(f"wrote {len(candidates)} candidate skills to {OUT.relative_to(ROOT)}")
    for group in CATALOGUE:
        names = [c["skill"] for c in candidates if c["group"] == group]
        print(f"  {group:16} {len(names):3}  {', '.join(names[:8])}{' ...' if len(names) > 8 else ''}")


if __name__ == "__main__":
    main()
