import Foundation

/// Starting vocabulary (brief 5).
///
/// Hand written and deliberately small. It covers what postings in this domain ask for, and it
/// is meant to grow from observed failures rather than from an attempt to enumerate the field.
///
/// Three lists, and the split between them matters:
///
/// - `aliases` are the same skill written differently. Evidence.
/// - `narrower` are strictly more specific things. Evidence: a chunk naming YOLOv8 does
///   demonstrate computer vision.
/// - `related` are words that travel alongside without demonstrating anything. "model",
///   "training", "pipeline". They widen a search usefully, and a validator that accepted them
///   would pass nearly any chunk, which is the opposite of a safety net (brief 6).
extension SkillVocabulary {
    public static let seed: [Entry] = [
        Entry(canonical: "Machine Learning",
              aliases: ["ML", "machine learning techniques", "machine learning algorithms"],
              narrower: ["supervised", "unsupervised", "classification", "regression",
                         "scikit-learn", "XGBoost", "random forest", "gradient boosting",
                         "hyperparameter", "cross-validation"],
              related: ["training", "model", "dataset", "evaluation", "accuracy", "benchmark"]),
        Entry(canonical: "Deep Learning",
              aliases: ["DL", "neural networks", "deep learning frameworks"],
              narrower: ["PyTorch", "TensorFlow", "Keras", "CNN", "RNN", "LSTM",
                         "transformer", "BERT", "fine-tuning", "U2-Net", "EfficientNet"],
              related: ["training", "model", "layers", "epochs", "quantized"]),
        Entry(canonical: "Computer Vision",
              // Not "vision" or "CV" on their own. "Vision insurance" in a benefits list was
              // reported as shown in the user's documents with a YOLO project as the proof, and in a
              // posting "CV" asks for a curriculum vitae far more often than for computer vision.
              aliases: ["image processing", "modern computer vision", "machine vision",
                        "vision models", "vision foundation models", "vision transformer",
                        "vision language models"],
              narrower: ["object detection", "segmentation", "YOLO", "YOLOv8", "YOLOv11",
                         "YOLOv26", "OpenCV", "SAM", "FastSAM", "U2-Net", "DINO",
                         "mAP", "IoU", "Dice", "bounding box", "colony counting"],
              related: ["image", "detection", "camera", "annotation", "CCTV", "Core ML"]),
        Entry(canonical: "Natural Language Processing",
              aliases: ["NLP", "language processing"],
              narrower: ["BERT", "DistilBERT", "tokenization", "text classification",
                         "summarization", "Whisper", "speech-to-text", "WER", "reranker"],
              related: ["transformer", "embedding", "text", "language"]),
        Entry(canonical: "Large Language Models",
              aliases: ["LLM", "LLMs", "LLM inference", "generative AI"],
              narrower: ["Llama", "GPT", "LangChain", "LangGraph", "prompt engineering",
                         "MLX", "Foundation Models", "quantized"],
              related: ["prompt", "agent", "inference", "context", "token"]),
        Entry(canonical: "Retrieval Augmented Generation",
              aliases: ["RAG", "RAG architectures", "retrieval-augmented generation"],
              narrower: ["vector database", "ChromaDB", "pgvector", "similarity search",
                         "reranker", "hybrid search", "BM25"],
              related: ["embedding", "retrieval", "chunk", "index"]),
        Entry(canonical: "Vector Databases",
              aliases: ["vector database", "vectordb", "vector databases", "similarity search"],
              narrower: ["ChromaDB", "pgvector", "FAISS", "cosine similarity"],
              related: ["embedding", "index", "vector"]),
        // Added from an observed failure, which is how this list is meant to grow. The model
        // found the right evidence for "recommendation systems" (a face-shape classifier that
        // recommends eyewear) and the validator threw it out, because with no entry here the
        // check falls back to hunting for that exact phrase and the documents say
        // "personalized recommendations" instead.
        Entry(canonical: "Recommendation Systems",
              aliases: ["recommender system", "recommendation system", "recommendations"],
              narrower: ["collaborative filtering", "content-based", "personalized recommendations",
                         "ranking", "recommends"],
              related: ["classification", "matching", "personalized"]),
        Entry(canonical: "Time Series Forecasting",
              aliases: ["time-series", "time series", "forecasting", "time-series modeling"],
              narrower: ["ARIMA", "LSTM", "seasonality", "backtest", "XAUUSD"],
              related: ["trading", "signal", "series", "trend"]),

        Entry(canonical: "Python", aliases: ["python3"],
              narrower: ["pandas", "numpy", "scikit-learn", "FastAPI", "PyTorch", "TensorFlow"],
              related: ["script", "notebook"]),
        Entry(canonical: "Swift", aliases: ["swiftui", "swift ui"],
              narrower: ["Xcode", "Core ML", "MLX", "Metal Performance Shaders", "SwiftData"],
              related: ["iOS", "macOS", "Apple"]),
        Entry(canonical: "SQL", aliases: [],
              narrower: ["PostgreSQL", "Postgres", "BigQuery", "schema design"],
              related: ["query", "database", "table"]),
        Entry(canonical: "PostgreSQL", aliases: ["postgres", "psql"],
              narrower: ["pgvector"], related: ["SQL", "database"]),
        Entry(canonical: "FastAPI", aliases: ["fast api"], narrower: [],
              related: ["Python", "API", "endpoint", "server"]),
        Entry(canonical: "Docker", aliases: ["containerization", "containers"],
              narrower: ["Dockerfile", "docker-compose"], related: ["deployment", "container"]),
        Entry(canonical: "PyTorch", aliases: ["torch", "pytorch"], narrower: [],
              related: ["training", "model", "tensor"]),
        Entry(canonical: "TensorFlow", aliases: ["tensorflow", "tf", "keras"], narrower: [],
              related: ["training", "model"]),
        Entry(canonical: "OpenCV", aliases: ["cv2", "open cv"], narrower: [],
              related: ["image", "detection"]),
        Entry(canonical: "Git", aliases: ["github", "version control"], narrower: [],
              related: ["repository", "commit"]),

        Entry(canonical: "Software Engineering",
              aliases: ["software development", "software engineer"],
              narrower: ["end-to-end pipeline", "microservices", "CI", "unit test"],
              related: ["pipeline", "deployment", "architecture", "production", "API", "system"]),
        // Postings ask for these as often as for any tool, and they are written in lower case
        // mid-sentence, where no capital letter marks them as a claim.
        Entry(canonical: "Agile",
              aliases: ["agile development", "agile methodology", "agile methodologies"],
              narrower: ["Scrum", "Kanban", "sprint planning"],
              related: ["sprint", "standup", "retrospective", "backlog"]),
        Entry(canonical: "Leadership",
              aliases: ["led a team", "team lead", "mentoring"],
              narrower: ["led", "mentored", "managed", "coordinated", "supervised a team"],
              related: ["collaborated", "partnered", "team"]),
        Entry(canonical: "Research",
              aliases: ["research experience", "publication"],
              narrower: ["published", "conference", "thesis", "peer-reviewed", "ICOIACT"],
              related: ["paper", "benchmark", "experiment", "study"]),
        Entry(canonical: "Computer Science Degree",
              aliases: ["computer science", "bachelor", "master", "degree"],
              narrower: ["Bachelor of Computer Science", "GPA", "Universitas", "University"],
              related: ["coursework", "education", "graduate"]),
    ]
}
