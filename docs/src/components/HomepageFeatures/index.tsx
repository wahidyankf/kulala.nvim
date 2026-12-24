import Heading from '@theme/Heading';
import type { JSX } from 'react';
import { clsx } from 'clsx';
import styles from './styles.module.css';

interface FeatureItem {
  readonly description: () => JSX.Element;
  readonly title: string;
}

const Feature = ({ description, title }: FeatureItem): JSX.Element => (
    <div className={clsx('col')}>
      <div className="text--center padding-horiz--md">
        <Heading as="h3">{title}</Heading>
        <div>{description()}</div>
      </div>
    </div>
  ),
  FeatureList: FeatureItem[] = [
    {
      description: () => (
        <>
          <p>A minimal REST-Client Interface for Neovim.</p>

          <p>Kulala is swahili for "rest" or "relax".</p>

          <p>It allows you to make HTTP requests from within Neovim.</p>

          <img
            src="https://github.com/mistweaverco/kulala.nvim/assets/1384938/d3b1e6a6-b91d-4572-a4f0-8a9aa26696d9"
            alt="Kulala.nvim in action gif"
          />
        </>
      ),
      title: 'Easy to Use',
    },
  ],
  HomepageFeatures = (): JSX.Element => (
    <section className={styles.features}>
      <div className="container">
        <div className="row">
          {FeatureList.map((props, idx) => (
            <Feature key={idx} {...props} />
          ))}
        </div>
      </div>
    </section>
  );

export { HomepageFeatures };
